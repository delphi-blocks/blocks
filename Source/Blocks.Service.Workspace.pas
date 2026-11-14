{******************************************************************************}
{                                                                              }
{  DelphiBlock Installer                                                       }
{                                                                              }
{  Copyright (c) Luca Minuti <code@lucaminuti.it>                              }
{  All rights reserved.                                                        }
{                                                                              }
{  https://github.com/delphi-blocks/blocks                                     }
{                                                                              }
{  Licensed under the Apache-2.0 license                                       }
{                                                                              }
{******************************************************************************}
unit Blocks.Service.Workspace;

interface

uses
  System.Classes,
  System.SysUtils,
  System.IOUtils,
  System.Generics.Collections,
  System.Types,
  System.Zip,
  Blocks.Model.Database,
  Blocks.Model.Config,
  Blocks.Model.Manifest,
  Blocks.JSON,
  Blocks.Core,
  Blocks.Service.Product;

type
  /// <summary>Options shared by the install/build/update/uninstall pipeline. Passed as a set so
  ///   call sites read as <c>[woOverwrite, woSilent]</c> instead of a row of positional booleans.
  ///   Not every option is meaningful for every entry point (e.g. <c>woBuildOnly</c> only applies to
  ///   install/build); the irrelevant ones are simply ignored.</summary>
  /// <remarks>
  ///   <c>woOverwrite</c>: replace the project directory if it already exists (propagates to dependencies).
  ///   <c>woBuildOnly</c>: skip the download and compile the already-extracted project.
  ///   <c>woSilent</c>: skip non-critical interactive prompts, taking the defaults.
  ///   <c>woForce</c>: on install, skip a conflicting dependency, or a package that seems to be already
  ///   installed outside Blocks, instead of raising or prompting; on uninstall, skip the dependents
  ///   confirmation prompt.
  ///   <c>woSkipExternalCheck</c>: do not look for an installation made outside Blocks of the requested
  ///   package (used by update, which reinstalls a package Blocks already owned). Not propagated to
  ///   dependencies.
  /// </remarks>
  TWorkspaceOption = (woOverwrite, woBuildOnly, woSilent, woForce, woSkipExternalCheck);
  TWorkspaceOptions = set of TWorkspaceOption;

  /// <summary>Outcome of checking which workspace owns a Delphi registry profile.</summary>
  /// <remarks>
  ///   <c>poClaim</c>: the profile is free (or its owner is gone, or the user chose to replace
  ///   it): the current workspace must be registered as its owner.
  ///   <c>poOwned</c>: the current workspace is already the registered owner.
  ///   <c>poIgnore</c>: another workspace owns it and the user chose to go on anyway.
  ///   <c>poSwitched</c>: <see cref="TWorkspace.WorkDir"/> now points at the owner workspace.
  /// </remarks>
  TProfileOwnership = (poClaim, poOwned, poIgnore, poSwitched);

  TWorkspace = class
  private
    class var
      FWorkDir: string;
      FConfig: TConfig;
      FDatabase: TDatabase;
      FDelphiRunningContinue: Boolean;
      // Ids of the dependencies skipped in this run because they seemed to be installed
      // outside Blocks. Kept in memory only (never recorded in the database): a skip
      // holds for one constraint, so it is asked again on every install.
      FSkippedDependencies: TDictionary<string, Boolean>;
    class function GetWorkDir: string; static;
    class function GetBlocksDir: string; static;
    class procedure SetWorkDir(const AValue: string); static;
    /// <summary>Moves to another workspace, dropping the cached config and database.</summary>
    class procedure SwitchWorkDir(const AWorkDir: string); static;
    /// <summary>Checks which workspace owns the Delphi profile <c>AProduct:ARegistryKey</c>
    ///   and, when it is another existing workspace, asks the user what to do.</summary>
    /// <exception cref="Exception">Raised when the user cancels the operation.</exception>
    class function ResolveProfileOwner(const AProduct, ARegistryKey: string): TProfileOwnership; static;
    /// <summary>Before the profile is taken from <paramref name="AOwnerDir"/>, warns about the
    ///   packages still installed there and asks for confirmation.</summary>
    class procedure ConfirmProfileReplace(const AOwnerDir: string); static;

    class function GetConfig: TConfig; static;
    class function GetDatabase: TDatabase; static;
    /// <summary>Rebuilds <c>.blocks\repository</c> from all the configured sources, then
    ///   its index.</summary>
    /// <remarks>
    ///   The sources are merged <b>by package id</b> (case-insensitive) into a staging folder:
    ///   the first source, in the order of the <c>sources</c> setting, that provides an id wins,
    ///   and the same id in a later source is skipped with a warning, so the versions of one
    ///   package never mix between sources. The staging folder replaces the repository only
    ///   when every source was read, so a failed download leaves the previous one in place.
    /// </remarks>
    class procedure RefreshRepository; static;
    /// <summary>Fetches one source (download for a URL, or a local folder) and merges its
    ///   packages into <paramref name="ATargetRepo"/>.</summary>
    /// <param name="ASources">Map <c>id -> source</c> of the packages merged so far; the
    ///   packages taken from this source are added to it.</param>
    class procedure MergeFromSource(
        const ASource, ATargetRepo: string;
        ASources: TDictionary<string, TPackageSource>
    ); static;
    /// <summary>Ensures <paramref name="ADir"/> does not exist before a fetch, applying the
    ///   overwrite/prompt policy when it does.</summary>
    class procedure EnsureCleanDir(const ADir: string; AOptions: TWorkspaceOptions); static;
    /// <summary>Rebuilds <c>.blocks\repository\index.json</c> from the local repository.</summary>
    /// <param name="ASources">Map <c>id -> source</c> recorded in the index entries.</param>
    class procedure RebuildIndex(ASources: TDictionary<string, TPackageSource>); static;
    /// <summary>Copies into <paramref name="ASource"/> the source the repository index
    ///   records for package <paramref name="AId"/>; leaves it empty when unknown.</summary>
    class procedure GetPackageSource(const AId: string; ASource: TPackageSource); static;
    /// <summary>Resolves an install/uninstall argument to a package id (<c>vendor.name</c>).</summary>
    /// <remarks>
    ///   The argument is first looked up as an id in the repository index (case-insensitive,
    ///   returning the canonical spelling), then as a package name; ambiguous names are
    ///   resolved interactively (or raise when <paramref name="ASilent"/> is true). An
    ///   argument with a dot that matches nothing is returned unchanged, as an id.
    /// </remarks>
    class function ResolvePackageId(const AArg: string; ASilent: Boolean = False): string; static;
    class procedure TestDelphiRunning(AProduct: TProduct); static;
    /// <summary>Resolves the Delphi product configured for the workspace.</summary>
    class function GetWorkspaceProduct: TProduct; static;
    /// <summary>Recursively installs the direct dependencies declared in a manifest.</summary>
    class procedure ResolveDependencies(AManifest: TManifest; AOptions: TWorkspaceOptions); static;
    /// <summary>Looks for traces of an installation of <paramref name="AManifest"/> made
    ///   outside Blocks and, when some are found, decides whether to install it anyway.</summary>
    /// <param name="AVersionConstraint">Constraint requested for the package, shown to the user.</param>
    /// <param name="ARequiredBy">Id of the package that requires it; empty for a top-level install.</param>
    /// <returns><c>True</c> to go on with the install (nothing found, or the user chose
    ///   "install anyway"); <c>False</c> to skip the package and rely on the existing
    ///   installation (user choice for a dependency, or <c>woForce</c>). A skipped dependency
    ///   is remembered for this run only, to be mentioned if its dependent fails to compile.</returns>
    /// <exception cref="Exception">Raised when the user aborts (the default answer), or with
    ///   <c>woSilent</c> (without <c>woForce</c>) when something is found.</exception>
    class function ConfirmExternalInstall(
        AManifest: TManifest;
        AProduct: TProduct;
        const AVersionConstraint, ARequiredBy: string;
        AOptions: TWorkspaceOptions
    ): Boolean; static;
    /// <summary>Fetches (unless build-only), compiles, registers the search paths and records
    ///   in the database a single already-resolved package. Does NOT resolve dependencies.</summary>
    class procedure BuildAndRegisterPackage(
        AManifest: TManifest;
        AProduct: TProduct;
        AOptions: TWorkspaceOptions
    ); static;
    /// <summary>Returns the ids of installed packages that declare <paramref name="APackageId"/>
    ///   among their direct dependencies (reverse dependencies).</summary>
    class function FindDependents(const APackageId: string): TArray<string>; static;
    /// <summary>Returns every installed package that depends on <paramref name="APackageId"/>
    ///   directly or transitively, in topological order (a package always comes after the
    ///   dependencies it requires within the set). The visited set also guards against cycles.</summary>
    class function FindAllDependents(const APackageId: string): TArray<string>; static;
    class constructor Create;
    class destructor Destroy;
  public
    /// <summary>Copies into <paramref name="ATargetRepo"/> the packages of a fetched
    ///   repository folder (<c>{vendor}\{name}\{version}</c>) whose id is not already in
    ///   <paramref name="ASources"/>, and adds them to it as coming from
    ///   <paramref name="ASource"/>. A package already in the map is skipped with a warning.</summary>
    /// <param name="ASourceRepo">The source's <c>.blocks\repository</c> folder.</param>
    /// <param name="ATargetRepo">Repository folder being built.</param>
    /// <param name="ASource">The source as configured (URL or local path).</param>
    /// <param name="ASources">Map <c>id -> source</c> with case-insensitive keys.</param>
    class procedure MergeRepositoryFolder(
        const ASourceRepo, ATargetRepo, ASource: string;
        ASources: TDictionary<string, TPackageSource>
    ); static;
    /// <summary>Get a refernce to the database of installed packages.</summary>
    class property Database: TDatabase read GetDatabase;
    /// <summary>Get a refernce to the workspace configuration.</summary>
    class property Config: TConfig read GetConfig;
    /// <summary>Initialises a directory as a Blocks workspace and sets <see cref="WorkDir"/>.</summary>
    /// <param name="AWorkDir">Directory to initialise as the workspace root.</param>
    /// <param name="AProduct">Target Delphi version name (e.g. <c>delphi13</c>); empty to select interactively.</param>
    /// <param name="ASources">Comma-separated package source URL(s) to use; empty keeps the configured/default source.</param>
    /// <param name="APlatforms">Comma-separated platform names to target; empty means "all" (and, when the
    ///   Delphi version is chosen interactively, the user is prompted to pick a subset).</param>
    /// <remarks>
    ///   Performs the following steps in order:
    ///   1. Sets <see cref="WorkDir"/> to <c>AWorkDir</c>.
    ///   2. Selects the target Delphi version, creates <see cref="BlocksDir"/> if absent and
    ///      persists the version in the workspace configuration.
    ///   3. Downloads the package repository archive from the canonical GitHub source
    ///      (<see cref="BlocksRepositoryUrl"/>).
    ///   4. Extracts the archive and installs <c>repository\</c> under <see cref="BlocksDir"/>.
    ///   Prompts the user before overwriting an existing repository folder.
    ///   Once the Delphi version is known, and before anything is written, checks that no
    ///   other workspace owns its registry profile (see <see cref="CheckProfileOwner"/>);
    ///   on success the workspace is registered as the owner of the profile.
    /// </remarks>
    /// <returns><c>False</c> when the user chose to move to the workspace that already owns
    ///   the profile: nothing is created in <c>AWorkDir</c> and <see cref="WorkDir"/> points at
    ///   that workspace. <c>True</c> when <c>AWorkDir</c> has been initialised.</returns>
    class function Initialize(
        const AWorkDir, AProduct, ARegistryKey: string;
        const ASources: string = '';
        const APlatforms: string = ''
    ): Boolean; static;

    /// <summary>Checks that the current workspace owns the registry profile of its Delphi
    ///   version, registering it when the profile is free.</summary>
    /// <remarks>A Delphi registry profile (<c>product:registrykey</c>) has a single library
    ///   path and PATH, so it must be used by one workspace only. The owners are recorded under
    ///   <c>HKCU\Software\Blocks\Workspaces</c>. When another existing workspace owns the
    ///   profile the user can cancel, take the profile over, move to that workspace (changing
    ///   <see cref="WorkDir"/>) or ignore the conflict.</remarks>
    /// <exception cref="Exception">Raised when the user cancels the operation.</exception>
    class procedure CheckProfileOwner; static;

    /// <summary>Refreshes the local repository cache by re-downloading the package list.</summary>
    class procedure UpdateRepositoryCache(const AWorkDir: string); static;

    /// <summary>Downloads, compiles and registers a package in the workspace.</summary>
    /// <param name="APackageName">Package id (<c>vendor.name</c>) or package name; resolved via the repository index.</param>
    /// <param name="AVersionConstraint">Version constraint string (e.g. <c>1.2.0</c>, <c>>=1.0.0</c>); empty for any version.</param>
    /// <param name="AOptions">Install options (see <see cref="TWorkspaceOption"/>): <c>woOverwrite</c>,
    ///   <c>woBuildOnly</c>, <c>woSilent</c>, <c>woForce</c>.</param>
    /// <param name="ARequiredBy">Id of the package that requires this one when the call is a transitive
    ///   dependency resolution; empty for a top-level install. A dependency suppresses the "use update"
    ///   hint on a version conflict (where switching the installed version would break another dependent
    ///   rather than fix anything), and is reported with its requirer when found installed outside Blocks.</param>
    class procedure Install(
        const APackageName, AVersionConstraint: string;
        AOptions: TWorkspaceOptions;
        const ARequiredBy: string = ''
    ); static;

    /// <summary>Removes a previously installed package from the workspace and the database.</summary>
    /// <param name="APackageName">Package id (<c>vendor.name</c>) or package name; resolved via the repository index.</param>
    /// <param name="AOptions">Uninstall options (see <see cref="TWorkspaceOption"/>); only <c>woForce</c>
    ///   is relevant here: it skips the confirmation prompt shown when other installed packages still
    ///   depend on this one, removing it anyway.</param>
    class procedure Uninstall(const APackageName: string; AOptions: TWorkspaceOptions); static;

    /// <summary>Updates an already-installed package to a new version, then recompiles its
    ///   dependents so their DCUs are rebuilt against the new version.</summary>
    /// <param name="APackageName">Package id (<c>vendor.name</c>) or package name; must be installed.</param>
    /// <param name="AVersionConstraint">Target version/constraint; empty proposes the highest release
    ///   within the installed major version (interactively, unless <c>woSilent</c> is set).</param>
    /// <param name="AOptions">Update options (see <see cref="TWorkspaceOption"/>); only <c>woSilent</c> is
    ///   relevant: it skips the interactive version prompt, taking the proposed version.</param>
    /// <remarks>When the compatibility checks report problems the update is refused (the user
    ///   must uninstall or update the conflicting packages first); it never leaves the workspace
    ///   in an invalid state. On success every direct and transitive dependent is recompiled.</remarks>
    class procedure Update(const APackageName, AVersionConstraint: string; AOptions: TWorkspaceOptions); static;

    /// <summary>Root directory of the current workspace.</summary>
    /// <remarks>
    ///   Returns the value set by the last call to <see cref="Initialize"/> or an explicit
    ///   property assignment. Defaults to the process current directory when not set.
    /// </remarks>
    class property WorkDir: string read GetWorkDir write SetWorkDir;

    /// <summary>Path to the Blocks settings directory (<c>WorkDir\.blocks</c>).</summary>
    class property BlocksDir: string read GetBlocksDir;

    class function Exists: Boolean;
  end;

implementation

uses
  System.JSON,
  System.Generics.Defaults,
  Blocks.Console,
  Blocks.Http,
  Blocks.GitHub,
  Blocks.Service.Fetcher,
  Blocks.Service.Script,
  Blocks.Model.Package,
  Blocks.Model.SysConfig;

// Name under which the owner of a Delphi registry profile is recorded, e.g. "delphi13:BDS".
function ProfileName(const AProduct, ARegistryKey: string): string;
begin
  Result := AProduct + ':' + ARegistryKey;
end;

// Canonical form of a workspace directory, so "C:\Work" and "c:\work\" compare equal.
function NormalizeDir(const ADir: string): string;
begin
  Result := ExcludeTrailingPathDelimiter(ExpandFileName(ADir));
end;

procedure NormalizePath(var APaths: TArray<string>; const ABasePath: string; AEnvironmentVariable: TStrings);
begin
  for var I := Low(APaths) to High(APaths) do
  begin
    APaths[I] := ExpandVariables(APaths[I], AEnvironmentVariable);
    if TPath.IsRelativePath(APaths[I]) then
    begin
      APaths[I] := ExpandFileName(TPath.Combine(ABasePath, APaths[I]));
    end;
  end;
end;

function GetDProjPath(
    const AProjectDir: string;
    AProduct: TProduct;
    AManifest: TManifest;
    APackageName: string
): string;
begin
  var LPackagesPath := AProduct.GetPackagesPath(AProjectDir, AManifest);
  Result := TPath.Combine(LPackagesPath, AProduct.ExpandPackageName(APackageName) + '.dproj');
end;

function GetPlatformPaths(
    const AManifest: TManifest;
    const ADprojName, AProjectDir, APlatform: string;
    AEnvironmentVariable: TStrings
): TPlatformPaths;
begin
  var LPlatformManifest := AManifest.Platforms[APlatform];
  var LPackage := TPackageProject.LoadFromFile(ADprojName);
  try
    AEnvironmentVariable.Values['Platform'] := APlatform;
    var LDLLSuffix := LPackage.LibSuffix;
    if SameText(LDLLSuffix, 'AUTO') then
      LDLLSuffix := AEnvironmentVariable.Values['PackageVersion'];

    AEnvironmentVariable.Values['DllSuffix'] := LDLLSuffix;

    var LSourcePath := LPlatformManifest.SourcePath.ToStringArray;
    NormalizePath(LSourcePath, AProjectDir, AEnvironmentVariable);

    // DCU paths are registered using the IDE's $(BLOCKSDIR) environment variable
    // (the workspace's .blocks folder) instead of an absolute path:
    //   $(BLOCKSDIR)\lib\<manifest name>\<Platform>[\debug]
    var LDcuBase := '$(BLOCKSDIR)\lib\' + AManifest.Name;

    Result.SourcePath := LSourcePath;
    Result.ReleaseDCUPath := [LDcuBase + '\' + APlatform];
    Result.DebugDCUPath := [LDcuBase + '\' + APlatform + '\debug'];
  finally
    LPackage.Free;
  end;
end;

// Runs the manifest scripts registered for an install/uninstall event
// (beforeInstall / afterInstall / beforeUninstall / afterUninstall), once per
// manifest. At this level only the workspace- and project-level paths are
// meaningful, so only those variables are exposed.
procedure RunManifestScripts(
    const AManifest: TManifest;
    const AEvent, AWorkspaceDir, AProjectDir: string;
    AProduct: TProduct;
    AConfig: TConfig
);
begin
  var LEnv := TStringList.Create;
  try
    LEnv.Values['WORKSPACE_PATH'] := AWorkspaceDir;
    LEnv.Values['PROJECT_PATH'] := AProjectDir;
    // Directory holding the manifest used for this install
    // ({WORKSPACE_PATH}\.blocks\repository\{vendor}\{name}\{version}).
    LEnv.Values['MANIFEST_PATH'] := TManifest.GetManifestPath(AWorkspaceDir, AManifest.Id, AManifest.Version);
    // The package-version suffix lets scripts target .dproj names that embed it
    // (e.g. $(PACKAGE_VERSION) in the "compile" command's path). SHORT_PACKAGE_VERSION
    // is the same suffix without its trailing zero (e.g. 37 instead of 370).
    LEnv.Values['PACKAGE_VERSION'] := AProduct.PackageVersionSuffix;
    LEnv.Values['SHORT_PACKAGE_VERSION'] := AProduct.ShortPackageVersionSuffix;
    // AProduct implements IScriptHelper, giving commands like "compile" a compiler;
    // AConfig carries the tool architecture a "compile" command needs.
    TScriptRunner.RunEvent(AManifest, AEvent, LEnv, AProduct, AConfig);
  finally
    LEnv.Free;
  end;
end;

{ TWorkspace }

class function TWorkspace.GetConfig: TConfig;
begin
  if not Assigned(FConfig) then
  begin
    FConfig := TConfig.Create(WorkDir);
    FConfig.Load;
  end;
  Result := FConfig;
end;

class function TWorkspace.GetDatabase: TDatabase;
begin
  if not Assigned(FDatabase) then
  begin
    FDatabase := TDatabase.Create;
    FDatabase.Load;
  end;
  Result := FDatabase;
end;

class function TWorkspace.GetWorkDir: string;
begin
  if FWorkDir <> '' then
    Result := FWorkDir
  else
    Result := GetCurrentDir;
end;

class constructor TWorkspace.Create;
begin
  FConfig := nil;
  FDatabase := nil;
  FSkippedDependencies := TDictionary<string, Boolean>.Create(TIStringComparer.Ordinal);
end;

class destructor TWorkspace.Destroy;
begin
  FConfig.Free;
  FDatabase.Free;
  FSkippedDependencies.Free;
end;

class function TWorkspace.Exists: Boolean;
begin
  Result :=
      TDirectory.Exists(TWorkspace.BlocksDir) and TFile.Exists(TPath.Combine(TWorkspace.BlocksDir, 'workspace.json'));
end;

class function TWorkspace.GetBlocksDir: string;
begin
  Result := TPath.Combine(GetWorkDir, '.blocks');
end;

class procedure TWorkspace.SetWorkDir(const AValue: string);
begin
  FWorkDir := ExcludeTrailingPathDelimiter(AValue);
end;

class procedure TWorkspace.SwitchWorkDir(const AWorkDir: string);
begin
  FreeAndNil(FConfig);
  FreeAndNil(FDatabase);
  SetWorkDir(AWorkDir);
end;

class function TWorkspace.ResolveProfileOwner(const AProduct, ARegistryKey: string): TProfileOwnership;
begin
  var LProfile := ProfileName(AProduct, ARegistryKey);
  var LOwnerDir := TSystemConfig.GetWorkspacePath(LProfile);
  if LOwnerDir = '' then
    Exit(poClaim);

  if SameText(NormalizeDir(LOwnerDir), NormalizeDir(WorkDir)) then
    Exit(poOwned);

  // An owner that is no longer a workspace (deleted or moved) is a stale entry:
  // take the profile over without bothering the user.
  if not TFile.Exists(TPath.Combine(LOwnerDir, '.blocks\workspace.json')) then
  begin
    TConsole.WriteLine(
        Format('The workspace registered for "%s" no longer exists (%s): replacing it.', [LProfile, LOwnerDir]),
        clYellow
    );
    Exit(poClaim);
  end;

  TConsole.WriteLine;
  TConsole.WriteWarning(Format('Delphi profile "%s" is already used by another workspace:', [LProfile]));
  TConsole.WriteLine('  ' + LOwnerDir, clYellow);
  TConsole.WriteLine('Workspaces sharing a profile overwrite each other''s library paths in the IDE.', clYellow);
  TConsole.WriteLine;
  TConsole.WriteLine('  [1] Cancel the operation');
  TConsole.WriteLine('  [2] Replace it with the current directory');
  TConsole.WriteLine('  [3] Move to that workspace and continue there');
  TConsole.WriteLine('  [4] Ignore and continue (not recommended)');
  TConsole.WriteLine;
  TConsole.Write('Select [1-4] (default: 1): ');
  var LChoice := Trim(TConsole.ReadLine);

  if LChoice = '2' then
  begin
    ConfirmProfileReplace(LOwnerDir);
    Exit(poClaim);
  end;

  if LChoice = '3' then
  begin
    SwitchWorkDir(LOwnerDir);
    TConsole.WriteLine('Using workspace: ' + LOwnerDir, clGreen);
    TConsole.WriteLine;
    Exit(poSwitched);
  end;

  if LChoice = '4' then
    Exit(poIgnore);

  raise Exception.Create('Operation cancelled by user.');
end;

class procedure TWorkspace.ConfirmProfileReplace(const AOwnerDir: string);
begin
  var LBlocksDir := TPath.Combine(AOwnerDir, '.blocks');
  // Loading a missing database would create it: only read an existing one.
  if not TFile.Exists(TPath.Combine(LBlocksDir, 'database.json')) then
    Exit;

  var LDatabase := TDatabase.Create(LBlocksDir);
  try
    LDatabase.Load;
    var LEntries := LDatabase.ListEntries;
    if Length(LEntries) = 0 then
      Exit;

    TConsole.WriteLine;
    TConsole
        .WriteWarning(Format('The workspace "%s" still has %d installed package(s):', [AOwnerDir, Length(LEntries)]));
    for var LEntry in LEntries do
      TConsole.WriteLine('  ' + LEntry, clYellow);
    TConsole.WriteLine('Their library paths and packages stay registered in the IDE and may conflict', clYellow);
    TConsole.WriteLine('with this workspace. Uninstalling them from that workspace first is safer.', clYellow);
    TConsole.WriteLine;
    TConsole.Write('Replace anyway? [Y/N] (default: N): ');
    if not SameText(Trim(TConsole.ReadLine), 'Y') then
      raise Exception.Create('Operation cancelled by user.');
  finally
    LDatabase.Free;
  end;
end;

class procedure TWorkspace.CheckProfileOwner;
begin
  // A workspace without a Delphi version has no profile to claim yet.
  if Config.Product = '' then
    Exit;

  var LProduct := Config.Product;
  var LRegistryKey :=
      if Config.RegistryKey = '' then 'BDS'
      else Config.RegistryKey;
  if ResolveProfileOwner(LProduct, LRegistryKey) = poClaim then
    TSystemConfig.SetWorkspacePath(ProfileName(LProduct, LRegistryKey), NormalizeDir(WorkDir));
end;

class function TWorkspace.ResolvePackageId(const AArg: string; ASilent: Boolean): string;
begin
  var LIndex := TRepositoryIndex.Create;
  try
    LIndex.Load;

    // Ids are case-insensitive: return the canonical spelling from the index, so
    // messages and the database use the manifest's case, not the user's.
    var LEntry := LIndex.FindById(AArg);
    if Assigned(LEntry) then
      Exit(LEntry.Id);

    // Not an id: try it as a package name (names may contain dots too).
    var LMatches := LIndex.FindByName(AArg);
    if (Length(LMatches) = 0) and AArg.Contains('.') then
      // Looks like an id that is not in the index (e.g. the index is stale):
      // let the caller report it against the repository.
      Exit(AArg);
    if Length(LMatches) = 0 then
      raise Exception.CreateFmt('Package "%s" not found in repository. Try to update the repository', [AArg]);
    if Length(LMatches) = 1 then
      Exit(LMatches[0].Id);

    if ASilent then
      raise Exception.CreateFmt(
          'Package name "%s" is ambiguous: %d matches. Use the full id (vendor.name)',
          [AArg, Length(LMatches)]);

    TConsole.WriteLine(Format('Multiple packages match name "%s":', [AArg]), clYellow);
    for var I := 0 to High(LMatches) do
      TConsole.WriteLine(Format('  [%d] %s', [I + 1, LMatches[I].Id]));
    TConsole.WriteLine;
    TConsole.Write(Format('Select [1-%d]: ', [Length(LMatches)]));
    var LInput := Trim(TConsole.ReadLine);
    var LIdx: Integer;
    if not (TryStrToInt(LInput, LIdx) and (LIdx >= 1) and (LIdx <= Length(LMatches))) then
      raise Exception.Create('Invalid selection');
    Result := LMatches[LIdx - 1].Id;
  finally
    LIndex.Free;
  end;
end;

class procedure TWorkspace.EnsureCleanDir(const ADir: string; AOptions: TWorkspaceOptions);
begin
  if not TDirectory.Exists(ADir) then
    Exit;

  if woOverwrite in AOptions then
  begin
    TDirectory.Delete(ADir, True);
    TConsole.WriteLine(Format('Directory "%s" removed.', [ADir]), clYellow);
  end
  else if woSilent in AOptions then
    raise Exception.CreateFmt('Directory "%s" already exists. Use /overwrite to replace it.', [ADir])
  else
  begin
    TConsole.WriteLine(Format('Directory "%s" already exists.', [ADir]), clYellow);
    TConsole.Write('Overwrite? [Y/N] (default: N): ');
    var LConfirm := TConsole.ReadLine;
    if not SameText(Trim(LConfirm), 'Y') then
      raise Exception.Create('Operation cancelled by user.');
    TDirectory.Delete(ADir, True);
    TConsole.WriteLine('Directory removed.', clYellow);
  end;
end;

class function TWorkspace.Initialize(
    const AWorkDir, AProduct, ARegistryKey: string;
    const ASources: string;
    const APlatforms: string
): Boolean;
begin
  SetWorkDir(AWorkDir);

  if ASources <> '' then
    Config.SetValue('sources', ASources);

  // Select Delphi version: explicit /product wins; else reuse the one already
  // saved in the workspace config; else prompt interactively.
  var LProductName := AProduct;
  var LRegistryKey := ARegistryKey;
  if LProductName = '' then
  begin
    LProductName := Config.Product;
    if LRegistryKey = '' then
      LRegistryKey := Config.RegistryKey;
  end;

  var LProductChosenInteractively := LProductName = '';
  var LSelectedProduct: TProduct;
  if LProductChosenInteractively then
    LSelectedProduct := TProduct.Choose
  else
  begin
    if LRegistryKey = '' then
      LRegistryKey := 'BDS';
    // Raises when the Delphi version itself is not installed.
    var LProfileExists: Boolean;
    LSelectedProduct := TProduct.FindForLaunch(LProductName, LRegistryKey, LProfileExists);
    if not LProfileExists then
      raise Exception.CreateFmt(
          'Registry profile "%s" does not exist yet for %s. Run "%s run %s:%s" first to let Delphi '
              + 'create it, then run init again.',
          [LRegistryKey, LSelectedProduct.DisplayName, AppExeName, LProductName, LRegistryKey]);
  end;

  // The profile check comes before anything is written, so cancelling (or moving to
  // the owner workspace) leaves this directory untouched.
  var LOwnership := ResolveProfileOwner(LSelectedProduct.VersionName, LSelectedProduct.RegistryKey);
  if LOwnership = poSwitched then
    Exit(False);

  if not TDirectory.Exists(GetBlocksDir) then
  begin
    TDirectory.CreateDirectory(GetBlocksDir);
    TConsole.WriteLine('Created: ' + GetBlocksDir, clGreen);
  end;

  Config.Product := LSelectedProduct.VersionName;
  Config.RegistryKey := LSelectedProduct.RegistryKey;
  TConsole.WriteLine('Selected version: ' + LSelectedProduct.DisplayName, clGreen);
  if not SameText(LSelectedProduct.RegistryKey, 'BDS') then
    TConsole.WriteLine('Registry key    : ' + LSelectedProduct.RegistryKey, clGreen);
  TConsole.WriteLine;

  // Select target platforms: explicit /platforms wins; otherwise, when the Delphi
  // version was chosen interactively and no platforms are configured yet, prompt
  // for a subset. An empty list means "all platforms".
  if APlatforms <> '' then
  begin
    var LPlatforms := LSelectedProduct.NormalizePlatforms(APlatforms.Split([',']));
    Config.Platforms.Clear;
    for var LPlatform in LPlatforms do
      Config.Platforms.Add(LPlatform);
  end
  else if LProductChosenInteractively and (Config.Platforms.Count = 0) then
  begin
    var LPlatforms := LSelectedProduct.ChoosePlatforms;
    Config.Platforms.Clear;
    for var LPlatform in LPlatforms do
      Config.Platforms.Add(LPlatform);
    TConsole.WriteLine;
  end;

  if Config.Platforms.Count = 0 then
    TConsole.WriteLine('Selected platforms: all', clGreen)
  else
    TConsole.WriteLine('Selected platforms: ' + string.Join(', ', Config.Platforms.ToStringArray), clGreen);
  TConsole.WriteLine;

  if Config.Sources.Count = 0 then
    raise Exception.Create('No sources configured. Use "blocks config /add sources=<url>" to add one.');

  if TDirectory.Exists(TPath.Combine(GetBlocksDir, 'repository')) then
    TConsole.WriteLine('Workspace already initialised, updating repository...', clCyan);

  RefreshRepository;

  if Config.UpdateDCPSearchPath then
    LSelectedProduct.CheckDCPPath(AWorkDir);

  LSelectedProduct.CheckEnvironment(AWorkDir);

  Config.Save;
  Database.TouchRepository;

  // Registered last, so a failed initialisation does not claim the profile.
  if LOwnership = poClaim then
    TSystemConfig.SetWorkspacePath(
        ProfileName(LSelectedProduct.VersionName, LSelectedProduct.RegistryKey),
        NormalizeDir(AWorkDir)
    );
  Result := True;
end;

class procedure TWorkspace.RebuildIndex(ASources: TDictionary<string, TPackageSource>);
begin
  TConsole.WriteLine('Building repository index...', clCyan);
  var LIndex := TRepositoryIndex.Build(ASources);
  try
    LIndex.Save;
    TConsole.WriteLine(Format('Index built: %d packages', [LIndex.Entries.Count]), clGreen);
  finally
    LIndex.Free;
  end;
end;

class procedure TWorkspace.GetPackageSource(const AId: string; ASource: TPackageSource);
begin
  ASource.Assign(nil);
  var LIndex := TRepositoryIndex.Create;
  try
    LIndex.Load;
    var LEntry := LIndex.FindById(AId);
    if Assigned(LEntry) then
      ASource.Assign(LEntry.Source);
  finally
    LIndex.Free;
  end;
end;

class procedure TWorkspace.RefreshRepository;
begin
  if Config.Sources.Count = 0 then
    raise Exception.Create('No sources configured. Use "blocks config /add sources=<url>" to add one.');

  var LRepoDir := TPath.Combine(GetBlocksDir, 'repository');
  var LStagingDir := TPath.Combine(GetBlocksDir, 'repository.new');
  TFileUtils.SafeDeleteDirectory(LStagingDir);
  TDirectory.CreateDirectory(LStagingDir);

  // Package ids are case-insensitive, so the map that decides which source owns an id is too.
  var LSources := TObjectDictionary<string, TPackageSource>.Create([doOwnsValues], TIStringComparer.Ordinal);
  try
    try
      for var LSource in Config.Sources do
        MergeFromSource(LSource, LStagingDir, LSources);
    except
      TFileUtils.SafeDeleteDirectory(LStagingDir);
      raise;
    end;

    TFileUtils.SafeDeleteDirectory(LRepoDir);
    TDirectory.Move(LStagingDir, LRepoDir);
    TConsole.WriteLine('Repository updated: ' + LRepoDir, clGreen);

    RebuildIndex(LSources);
  finally
    LSources.Free;
  end;
end;

class procedure TWorkspace.MergeRepositoryFolder(
    const ASourceRepo, ATargetRepo, ASource: string;
    ASources: TDictionary<string, TPackageSource>
);
begin
  for var LVendorDir in TDirectory.GetDirectories(ASourceRepo) do
  begin
    var LVendor := TPath.GetFileName(LVendorDir);
    for var LPackageDir in TDirectory.GetDirectories(LVendorDir) do
    begin
      var LPackage := TPath.GetFileName(LPackageDir);
      var LId := LVendor + '.' + LPackage;

      var LOwner: TPackageSource;
      if ASources.TryGetValue(LId, LOwner) then
      begin
        TConsole.WriteWarning(Format('Skipping %s from %s: already provided by %s', [LId, ASource, LOwner.Url]));
        Continue;
      end;

      // On a case-insensitive file system a vendor folder already created by another
      // source with a different case is reused, which is fine: ids do not collide.
      TDirectory.Copy(LPackageDir, TPath.Combine([ATargetRepo, LVendor, LPackage]));

      var LNewSource := TPackageSource.Create;
      LNewSource.SourceType := TPackageSource.SourceTypeBlocks;
      LNewSource.Url := ASource;
      ASources.Add(LId, LNewSource);
    end;
  end;
end;

class procedure TWorkspace.MergeFromSource(
    const ASource, ATargetRepo: string;
    ASources: TDictionary<string, TPackageSource>
);
begin
  var DownloadDir := '';
  var SourceRepo: string;

  if ASource.StartsWith('http', True) then
  begin
    DownloadDir := TPath.Combine(GetBlocksDir, 'download');
    var ZipPath := TPath.Combine(DownloadDir, 'repository.zip');

    TFileUtils.SafeDeleteDirectory(DownloadDir);
    TDirectory.CreateDirectory(DownloadDir);

    TConsole.WriteLine(Format('Fetching repository info from "%s"...', [ASource]), clCyan);
    var RepoInfo := TGitHub.GetGitHubInfo(ASource);
    TConsole.WriteLine('  Branch : ' + RepoInfo.DefaultBranch);
    TConsole.WriteLine('  Latest : ' + RepoInfo.LatestCommit);
    TConsole.WriteLine;

    var ZipUrl := TGitHub.GetGitHubZipUrl(RepoInfo.Owner, RepoInfo.Repo, RepoInfo.LatestCommit);

    TConsole.WriteLine('Downloading repository...', clCyan);
    THttpUtils.DownloadFile(ZipUrl, ZipPath);

    TConsole.WriteLine('Extracting...', clCyan);
    var ExtractDir := TPath.Combine(DownloadDir, 'extract');
    TDirectory.CreateDirectory(ExtractDir);
    TZipFile.ExtractZipFile(ZipPath, ExtractDir);

    // GitHub wraps content in a subdirectory (e.g. "my-blocks-repository-abc1234")
    var InnerDirs := TDirectory.GetDirectories(ExtractDir);
    if Length(InnerDirs) = 0 then
      raise Exception.Create('Unexpected zip structure: no subdirectory found.');

    SourceRepo := TPath.Combine(InnerDirs[0], '.blocks\repository');
    if not TDirectory.Exists(SourceRepo) then
      raise Exception.Create('Repository folder not found in downloaded archive: .blocks\repository');
  end
  else
  begin
    SourceRepo := TPath.Combine(ASource, '.blocks\repository');
    if not TDirectory.Exists(SourceRepo) then
      raise Exception.CreateFmt('Source folder not found: %s', [SourceRepo]);
    TConsole.WriteLine('Using local repository: ' + SourceRepo, clCyan);
    TConsole.WriteLine;
  end;

  try
    MergeRepositoryFolder(SourceRepo, ATargetRepo, ASource, ASources);
  finally
    if DownloadDir <> '' then
      TFileUtils.SafeDeleteDirectory(DownloadDir);
  end;
end;

class procedure TWorkspace.TestDelphiRunning(AProduct: TProduct);
begin
  if FDelphiRunningContinue then
    Exit;

  if not AProduct.IsRunning then
    Exit;

  TConsole.WriteLine;
  TConsole.WriteWarning('The following Delphi instance is currently open:');
  TConsole.WriteLine('  - ' + AProduct.DisplayName, clYellow);
  TConsole.WriteLine('  Closing Delphi before continuing is strongly recommended,', clYellow);
  TConsole.WriteLine('  otherwise the installation may not work correctly.', clYellow);
  TConsole.WriteLine;
  TConsole.Write('Continue anyway? [y/N]: ');
  var LAnswer := Trim(TConsole.ReadLine);
  if (LAnswer = '') or not SameText(Copy(LAnswer, 1, 1), 'y') then
  begin
    TConsole.WriteLine('Aborted.', clYellow);
    Halt(1);
  end;

  FDelphiRunningContinue := True;
end;

class function TWorkspace.GetWorkspaceProduct: TProduct;
begin
  var LProduct := Config.Product;
  if LProduct = '' then
    raise Exception.Create('No Delphi version configured. Run "blocks init /product <version>" first.');
  Result := TProduct.Find(LProduct, Config.RegistryKey);
  TestDelphiRunning(Result);
end;

class function TWorkspace.FindDependents(const APackageId: string): TArray<string>;
begin
  Result := [];
  // Dependencies uses a case-insensitive comparer, so ContainsKey matches the id
  // regardless of casing.
  for var LEntry in Database.Packages do
    if not SameText(LEntry.Key, APackageId) and LEntry.Value.Dependencies.ContainsKey(APackageId) then
      Result := Result + [LEntry.Key];
end;

class function TWorkspace.FindAllDependents(const APackageId: string): TArray<string>;
var
  LClosure: TDictionary<string, Boolean>;
  LVisited: TDictionary<string, Boolean>;
  LOrdered: TList<string>;

  // Reverse-transitive closure: collect every package that depends on AId, then
  // their dependents, and so on. The closure membership check stops cycles.
  procedure CollectClosure(const AId: string);
  begin
    for var LDependent in FindDependents(AId) do
      if not LClosure.ContainsKey(LDependent) then
      begin
        LClosure.Add(LDependent, True);
        CollectClosure(LDependent);
      end;
  end;

  // Post-order DFS over the forward dependency edges restricted to the closure:
  // a package is emitted only after the dependencies it requires within the set,
  // yielding a topological order (dependencies before dependents).
  procedure TopoVisit(const AId: string);
  begin
    if LVisited.ContainsKey(AId) then
      Exit;
    LVisited.Add(AId, True);
    for var LDep in Database.Packages[AId].Dependencies.Keys do
      if LClosure.ContainsKey(LDep) then
        TopoVisit(LDep);
    LOrdered.Add(AId);
  end;

begin
  LClosure := TDictionary<string, Boolean>.Create(TIStringComparer.Ordinal);
  LVisited := TDictionary<string, Boolean>.Create(TIStringComparer.Ordinal);
  LOrdered := TList<string>.Create;
  try
    CollectClosure(APackageId);
    for var LId in LClosure.Keys do
      TopoVisit(LId);
    Result := LOrdered.ToArray;
  finally
    LOrdered.Free;
    LVisited.Free;
    LClosure.Free;
  end;
end;

class procedure TWorkspace.ResolveDependencies(AManifest: TManifest; AOptions: TWorkspaceOptions);
begin
  if AManifest.Dependencies.IsEmpty then
    Exit;

  TConsole.WriteLine('Resolving dependencies...', clCyan);
  for var LDependency in AManifest.Dependencies do
    TWorkspace.Install(LDependency.Key, LDependency.Value, AOptions - [woSkipExternalCheck], AManifest.Id);
  TConsole.WriteLine;
end;

class function TWorkspace.ConfirmExternalInstall(
    AManifest: TManifest;
    AProduct: TProduct;
    const AVersionConstraint, ARequiredBy: string;
    AOptions: TWorkspaceOptions
): Boolean;
begin
  Result := True;
  var LTraces := AProduct.FindExternalTraces(WorkDir, AManifest, Config);
  if Length(LTraces) = 0 then
    Exit;

  var LIsDependency := ARequiredBy <> '';
  var LConstraint :=
      if AVersionConstraint <> '' then AVersionConstraint
      else 'any version';

  TConsole.WriteLine;
  if LIsDependency then
    TConsole.WriteWarning(
        Format(
            'Dependency %s (required by %s: %s) seems to be already installed outside Blocks:',
            [AManifest.Id, ARequiredBy, LConstraint]
        )
    )
  else
    TConsole.WriteWarning(Format('Possible existing installation of %s detected outside Blocks:', [AManifest.Id]));

  var LHasSharedDcp := False;
  for var LTrace in LTraces do
  begin
    var LLabel :=
        if LTrace.Source = etKnownPackages then 'Known Packages:'
        else if LTrace.Source = etDisabledPackages then 'Disabled Packages:'
        else 'Shared DCP folder:';
    TConsole.WriteLine(Format('  - %-19s %s', [LLabel, LTrace.Path]), clYellow);
    if LTrace.Source = etSharedDcp then
      LHasSharedDcp := True;
  end;
  // The shared DCP folder is on the library path of every registry profile, so a
  // same-named DCP there can be picked up even when this profile never installed it.
  if LHasSharedDcp then
    TConsole.WriteLine('  (the shared DCP folder is on the library path of every registry profile)', clYellow);
  TConsole.WriteLine;

  // Abort is the recommended answer: the user removes the external installation and
  // retries, so that Blocks manages the library.
  var LAbortMessage :=
      Format(
          'Installation of %s aborted: it seems to be already installed outside Blocks.'
              + sLineBreak
              + 'Remove the existing installation (see the files listed above) and run the install again',
          [AManifest.Id]
      );

  // /force: skip and rely on the existing installation. "Install anyway" is never
  // taken automatically, since it almost certainly fails (duplicate units).
  if woForce in AOptions then
  begin
    if LIsDependency then
    begin
      TConsole.WriteWarning(Format('Skipping %s: the existing installation will be used (/force).', [AManifest.Id]));
      FSkippedDependencies.AddOrSetValue(AManifest.Id, True);
    end
    else
      TConsole
          .WriteWarning(Format('%s not installed: the existing installation will be used (/force).', [AManifest.Id]));
    TConsole.WriteLine;
    Exit(False);
  end;

  if woSilent in AOptions then
    raise Exception.Create(LAbortMessage + ', or use /force to skip it and keep the existing installation.');

  TConsole.WriteLine('  [A] Abort (recommended): remove the existing installation, then install again with Blocks');
  if LIsDependency then
    TConsole.WriteLine(Format('  [S] Skip it and use the existing installation (it must satisfy %s)', [LConstraint]));
  TConsole.WriteLine('  [I] Install it anyway (NOT recommended: duplicate-unit errors are very likely,', clYellow);
  TConsole.WriteLine('      and you would end up with two copies of the library)', clYellow);

  while True do
  begin
    TConsole.Write('Choice (default: A): ');
    var LAnswer := UpperCase(Trim(TConsole.ReadLine));
    if (LAnswer = '') or (LAnswer = 'A') then
      raise Exception.Create(LAbortMessage + '.')
    else if LIsDependency and (LAnswer = 'S') then
    begin
      TConsole.WriteLine(Format('Skipped %s: the existing installation will be used.', [AManifest.Id]), clYellow);
      TConsole.WriteLine;
      FSkippedDependencies.AddOrSetValue(AManifest.Id, True);
      Exit(False);
    end
    else if LAnswer = 'I' then
    begin
      TConsole.WriteWarning(Format('Installing %s although another installation was detected.', [AManifest.Id]));
      TConsole.WriteLine;
      Exit(True);
    end;
  end;
end;

class procedure TWorkspace.BuildAndRegisterPackage(
    AManifest: TManifest;
    AProduct: TProduct;
    AOptions: TWorkspaceOptions
);
begin
  var LProjectDir := TPath.Combine(WorkDir, AManifest.Name);

  // A meta-package (repository type "none") declares only dependencies: it has
  // nothing to fetch, compile or register, but it is still recorded in the database.
  var LIsMeta := AManifest.IsMeta;

  // beforeInstall scripts
  RunManifestScripts(AManifest, TScriptRunner.EventBeforeInstall, WorkDir, LProjectDir, AProduct, Config);

  if not LIsMeta then
  begin
    if not (woBuildOnly in AOptions) then
    begin
      // Fetch the package sources according to the repository type
      TConsole.WriteLine('--- ' + AManifest.Id + ' / ' + AManifest.Name + ' ---', clWhite);
      TConsole.WriteLine('Version: ' + AManifest.Version, clCyan);
      EnsureCleanDir(LProjectDir, AOptions);
      // beforeFetchSources scripts (the sources are not on disk yet)
      RunManifestScripts(AManifest, TScriptRunner.EventBeforeFetchSources, WorkDir, LProjectDir, AProduct, Config);
      var LFetcher := TRepositoryFetcher.ForRepository(AManifest.Repository);
      LFetcher.FetchTo(AManifest.Repository, LProjectDir);
      TConsole.WriteLine('Project downloaded to: ' + LProjectDir, clGreen);
      TConsole.WriteLine;
      // afterFetchSources scripts (the sources are now in LProjectDir)
      RunManifestScripts(AManifest, TScriptRunner.EventAfterFetchSources, WorkDir, LProjectDir, AProduct, Config);
    end
    else
    begin
      if not TDirectory.Exists(LProjectDir) then
        raise Exception.CreateFmt('Build-only mode: project directory not found: %s', [LProjectDir]);
      TConsole.WriteLine;
    end;

    // Compile (restricted to the workspace's enabled platforms, if any)
    AProduct.BuildPackages(WorkDir, LProjectDir, AManifest, Config);

    // Update product paths
    var LEnvironmentVariables := TStringList.Create;
    try
      AProduct.FillEnvironmentVariables(LEnvironmentVariables);
      for var LPlatformPair in AManifest.Platforms do
      begin
        // Skip platforms the workspace does not target (empty filter = all).
        if not Config.IsPlatformEnabled(LPlatformPair.Key) then
          Continue;

        var LPackagesPath := AProduct.GetPackagesPath(LProjectDir, AManifest);

        for var LPackage in AManifest.Packages do
        begin
          // Packages that do not target this product were never built, so skip their paths too.
          if not LPackage.SupportsProduct(AProduct.VersionName) then
            Continue;

          // Design-time packages are not built on runtime-only platforms, so skip their paths too.
          if LPlatformPair.Value.RuntimeOnly and LPackage.IsDesignTime then
            Continue;

          var DprojPath := TPath.Combine(LPackagesPath, AProduct.ExpandPackageName(LPackage.Name) + '.dproj');
          var LPlatformPaths :=
              GetPlatformPaths(AManifest, DprojPath, LProjectDir, LPlatformPair.Key, LEnvironmentVariables);
          AProduct.UpdateSearchPaths(LPlatformPair.Key, LProjectDir, LPlatformPaths);
        end;
      end;
    finally
      LEnvironmentVariables.Free;
    end;
  end;

  // Update database (record the direct dependencies too)
  if not (woBuildOnly in AOptions) then
  begin
    var LSource := TPackageSource.Create;
    try
      GetPackageSource(AManifest.Id, LSource);
      Database.Update(AManifest.Id, AManifest.Version, AManifest.Dependencies, LSource);
    finally
      LSource.Free;
    end;
  end;

  // afterInstall scripts
  RunManifestScripts(AManifest, TScriptRunner.EventAfterInstall, WorkDir, LProjectDir, AProduct, Config);

  TConsole.WriteLine;
  TConsole.WriteLine('============================================', clGreen);
  TConsole.WriteLine('  Done!', clGreen);
  if LIsMeta then
    TConsole.WriteLine('  Meta-package : ' + AManifest.Id + '@' + AManifest.Version, clGreen)
  else
  begin
    TConsole.WriteLine('  Project  : ' + LProjectDir, clGreen);
    TConsole.WriteLine('  Packages : ' + AProduct.GetPackagesPath(LProjectDir, AManifest), clGreen);
  end;
  TConsole.WriteLine('============================================', clGreen);
  TConsole.WriteLine;
end;

class procedure TWorkspace.Install(
    const APackageName, AVersionConstraint: string;
    AOptions: TWorkspaceOptions;
    const ARequiredBy: string
);
begin
  var LPackageId := ResolvePackageId(APackageName, woSilent in AOptions);
  var LManifest := TManifest.GetManifest(LPackageId, AVersionConstraint);
  try
    TConsole.WriteLine('Config: ' + LPackageId, clDkGray);
    TConsole.WriteLine;

    TConsole.WriteLine('Workspace: ' + WorkDir, clDkGray);
    TConsole.WriteLine;

    // Step 3 — Delphi version (read from workspace configuration)
    var LSelectedProduct := GetWorkspaceProduct;

    // Step 4 — In build-only mode the package must already be installed
    if woBuildOnly in AOptions then
    begin
      if Database.InstalledVersion(LManifest.Id) = '' then
        raise Exception.CreateFmt(
            'Cannot build %s: the package is not installed. Run "blocks install %s" first.',
            [LManifest.Id, LManifest.Id]);
    end
    // Step 4b — Version compatibility check (unless -Overwrite)
    else if not (woOverwrite in AOptions) then
    begin
      var LInstalledVer := Database.InstalledVersion(LManifest.Id);
      if LInstalledVer <> '' then
      begin
        var LInstalledSemVer: TSemVer;
        if TSemVer.TryParse(LInstalledVer, LInstalledSemVer)
            and LInstalledSemVer.MatchesConstraint(AVersionConstraint) then
        begin
          TConsole.WriteLine('Already installed: ' + LManifest.Id + ' ' + LInstalledVer, clGreen);
          TConsole.WriteLine;
          Exit;
        end
        else
        begin
          if woForce in AOptions then
          begin
            TConsole.WriteWarning(
                Format(
                    'Version conflict: %s installed %s, required %s — skipping (/force)',
                    [LManifest.Id, LInstalledVer, AVersionConstraint]
                )
            );
            TConsole.WriteLine;
            Exit;
          end
          else
          begin
            var LMessage :=
                Format(
                    'Version conflict: %s installed %s, required %s',
                    [LManifest.Id, LInstalledVer, AVersionConstraint]
                );
            // Only suggest "update" for a top-level install: there switching the
            // installed version is what the user wants. For a transitive dependency
            // the conflict is structural (another dependent pinned it), so update
            // would not help and the hint would be misleading.
            if ARequiredBy = '' then
              LMessage :=
                  LMessage
                      + sLineBreak
                      + Format(
                          'To change the installed version run: blocks update %s@%s',
                          [LManifest.Id, AVersionConstraint]);
            raise Exception.Create(LMessage);
          end;
        end;
      end;
    end;

    // Step 5 — Make sure the package targets the selected Delphi version before
    // downloading anything, so an unsupported version fails fast.
    if not LManifest.IsProductSupported(LSelectedProduct.VersionName) then
      raise Exception
          .CreateFmt('No compatible package found for "%s". Delphi version too old?', [LSelectedProduct.DisplayName]);

    // Step 5b — Installation made outside Blocks (by hand, vendor setup, GetIt, bundled
    // with Delphi). Checked before the dependencies, so aborting (or skipping) a top-level
    // package leaves nothing behind. Asked every time: nothing is remembered.
    if not (woBuildOnly in AOptions)
        and not (woSkipExternalCheck in AOptions)
        and not ConfirmExternalInstall(LManifest, LSelectedProduct, AVersionConstraint, ARequiredBy, AOptions) then
      Exit;

    // Step 6 — Dependencies
    ResolveDependencies(LManifest, AOptions);

    // Steps 6.5–11 — fetch, compile, register search paths, record in database,
    // run scripts and print the completion banner for this package. A meta-package
    // (repository type "none") skips the fetch/compile/register steps inside but is
    // still recorded in the database.
    try
      BuildAndRegisterPackage(LManifest, LSelectedProduct, AOptions);
    except
      on E: Exception do
      begin
        // A failure caused by a skipped dependency surfaces as a compiler error that
        // does not mention it: remind the user which ones were skipped.
        var LSkipped := '';
        for var LDependency in LManifest.Dependencies do
          if FSkippedDependencies.ContainsKey(LDependency.Key) then
            LSkipped := LSkipped + sLineBreak + Format('  - %s (required: %s)', [LDependency.Key, LDependency.Value]);
        if LSkipped <> '' then
          E.Message :=
              E.Message
                  + sLineBreak
                  + Format(
                      'Note: these dependencies of %s were skipped and the installation made outside Blocks '
                          + 'is used instead; check that it is reachable and satisfies the constraint:',
                      [LManifest.Id])
                  + LSkipped;
        raise;
      end;
    end;
  finally
    LManifest.Free;
  end;
end;

class procedure TWorkspace.Uninstall(const APackageName: string; AOptions: TWorkspaceOptions);
begin
  var LPackageId := ResolvePackageId(APackageName, woSilent in AOptions);
  TConsole.WriteLine('Config: ' + LPackageId, clDkGray);
  TConsole.WriteLine;

  TConsole.WriteLine('Workspace: ' + WorkDir, clDkGray);
  TConsole.WriteLine;

  // Step 3 — Delphi version (read from workspace configuration)
  var LSelectedProduct := GetWorkspaceProduct;

  // Step 4 — Check that the package is actually installed
  var LInstalledVer := Database.InstalledVersion(LPackageId);
  if LInstalledVer = '' then
  begin
    TConsole.WriteWarning('Not installed: ' + LPackageId);
    TConsole.WriteLine;
    Exit;
  end;

  // Step 4.4 — Warn if other installed packages still depend on this one. The
  // dependency is removed anyway if the user confirms (or /force is given): a
  // dependency may also be used directly, so removal is always the user's call.
  var LDependents := FindDependents(LPackageId);

  if Length(LDependents) > 0 then
  begin
    TConsole.WriteWarning(Format('%s is required by: %s', [LPackageId, string.Join(', ', LDependents)]));
    if woForce in AOptions then
      TConsole.WriteLine('Removing anyway (/force).', clYellow)
    else
    begin
      TConsole.Write('Remove it anyway? [y/N]: ');
      var LAnswer := Trim(TConsole.ReadLine);
      if (LAnswer = '') or not SameText(Copy(LAnswer, 1, 1), 'y') then
      begin
        TConsole.WriteLine('Aborted.', clYellow);
        TConsole.WriteLine;
        Exit;
      end;
    end;
    TConsole.WriteLine;
  end;

  var LManifest := TManifest.GetManifest(LPackageId, LInstalledVer);
  try
    var LProjectDir := TPath.Combine(WorkDir, LManifest.Name);

    // Step 4.5 — beforeUninstall scripts (project files still present)
    RunManifestScripts(LManifest, TScriptRunner.EventBeforeUninstall, WorkDir, LProjectDir, LSelectedProduct, Config);

    // Step 5 - Unregister all packages
    var LEnvironmentVariables := TStringList.Create;
    try
      LSelectedProduct.FillEnvironmentVariables(LEnvironmentVariables);
      for var LPackage in LManifest.Packages do
      begin
        // Packages that do not target this product were never installed, so skip unregistering them.
        if not LPackage.SupportsProduct(LSelectedProduct.VersionName) then
          Continue;

        var LPackagesPath := LSelectedProduct.GetPackagesPath(LProjectDir, LManifest);
        var DprojPath := TPath.Combine(LPackagesPath, LSelectedProduct.ExpandPackageName(LPackage.Name) + '.dproj');
        var LPackageProject := TPackageProject.LoadFromFile(DprojPath);
        try
          for var LPlatformPair in LManifest.Platforms do
          begin
            // Skip platforms the workspace does not target (empty filter = all),
            // mirroring the install-time filter so we only clean what we built.
            if not Config.IsPlatformEnabled(LPlatformPair.Key) then
              Continue;

            // Mirror the install/build filter: only platforms that were actually
            // buildable (active + compiler installed) ever produced output to
            // clean up, so skip the rest to avoid spurious delete warnings.
            if not LSelectedProduct.IsPlatformBuildable(LPlatformPair.Key) then
              Continue;

            if LPackage.IsDesignTime and (not LSelectedProduct.DesignTimeSupport(LPlatformPair.Key)) then
              Continue;

            if LPackage.IsDesignTime then
              LSelectedProduct.UninstallPackage(LPackage, WorkDir, DprojPath, LPlatformPair);

            var LPlatformPaths :=
                GetPlatformPaths(LManifest, DprojPath, LProjectDir, LPlatformPair.Key, LEnvironmentVariables);
            LSelectedProduct.DeleteSearchPaths(LPlatformPair.Key, LProjectDir, LPlatformPaths);

            LSelectedProduct.RemovePackage(WorkDir, LPackageProject, LPlatformPair);
          end;
        finally
          LPackageProject.Free;
        end;
      end;
    finally
      LEnvironmentVariables.Free;
    end;

    // Step 5.5 — Unregister any IDE experts pointing into this package's blocks lib folder
    LSelectedProduct.UnregisterExperts(WorkDir, LManifest.Name);

    // Step 6 — Remove project directory. A meta-package (repository type "none")
    // never created one, so its absence is expected and not worth a warning.
    if TDirectory.Exists(LProjectDir) then
    begin
      TDirectory.Delete(LProjectDir, True);
      TConsole.WriteLine('Removed: ' + LProjectDir);
    end
    else if not LManifest.IsMeta then
      TConsole.WriteLine('Directory not found: ' + LProjectDir, clYellow);

    // Step 6.4 — Remove generated C++ header files (.hpp). Unlike the DCU tree,
    // the hpp output ($(BLOCKSDIR)\<Platform>\hpp[\debug]) is shared by every
    // package, so we cannot delete the folder wholesale: we remove only the .hpp
    // whose name matches one of this package's .dcu files.
    var LBlocksDir := TPath.Combine(WorkDir, '.blocks');
    var LRemovedHppCount := 0;
    for var LPlatformPair in LManifest.Platforms do
    begin
      // Both build configs are compiled (release in the platform root, debug in a
      // "debug" subfolder), each with its own hpp output folder.
      for var LSuffix in ['', 'debug'] do
      begin
        var LDcuPlatformDir := TPath.Combine([LBlocksDir, 'lib', LManifest.Name, LPlatformPair.Key, LSuffix]);
        if not TDirectory.Exists(LDcuPlatformDir) then
          Continue;

        var LHppDir := TPath.Combine([LBlocksDir, LPlatformPair.Key, 'hpp', LSuffix]);

        // Candidate hpp files: one per produced .dcu, plus one named after each
        // package (Delphi emits a header named after the package itself too).
        var LHppFiles: TArray<string> := [];
        for var LDcuFile in TDirectory.GetFiles(LDcuPlatformDir, '*.dcu') do
          LHppFiles := LHppFiles + [TPath.Combine(LHppDir, TPath.GetFileNameWithoutExtension(LDcuFile) + '.hpp')];
        for var LPackage in LManifest.Packages do
          LHppFiles := LHppFiles + [TPath.Combine(LHppDir, LSelectedProduct.ExpandPackageName(LPackage.Name) + '.hpp')];

        // Not every .dcu/package has a generated .hpp, so a missing file is normal.
        for var LHppFile in LHppFiles do
          if TFile.Exists(LHppFile) then
          begin
            TFile.Delete(LHppFile);
            Inc(LRemovedHppCount);
          end;
      end;
    end;
    if LRemovedHppCount > 0 then
      TConsole.WriteLine(Format('Removed %d generated C++ header file(s).', [LRemovedHppCount]));

    // Step 6.5 — Remove the package's DCU output folder (.blocks\lib\<name>).
    // RemovePackage only deletes the bpl/dcp/rsm artifacts, so the DCU tree
    // produced under $(BLOCKSDIR)\lib\<name> would otherwise be left orphaned.
    var LDcuDir := TPath.Combine([WorkDir, '.blocks', 'lib', LManifest.Name]);
    if TDirectory.Exists(LDcuDir) then
    begin
      TDirectory.Delete(LDcuDir, True);
      TConsole.WriteLine('Removed: ' + LDcuDir);
    end;

    // Step 7 — Remove from database
    Database.RemoveEntry(LManifest.Id);

    // Step 8 — afterUninstall scripts
    RunManifestScripts(LManifest, TScriptRunner.EventAfterUninstall, WorkDir, LProjectDir, LSelectedProduct, Config);

    TConsole.WriteLine;
    TConsole.WriteLine('Uninstalled: ' + LManifest.Name + ' ' + LInstalledVer, clGreen);
    TConsole.WriteLine;
  finally
    LManifest.Free;
  end;
end;

class procedure TWorkspace.Update(const APackageName, AVersionConstraint: string; AOptions: TWorkspaceOptions);
begin
  var LPackageId := ResolvePackageId(APackageName, woSilent in AOptions);
  TConsole.WriteLine('Config: ' + LPackageId, clDkGray);
  TConsole.WriteLine;
  TConsole.WriteLine('Workspace: ' + WorkDir, clDkGray);
  TConsole.WriteLine;

  // Step 1 — The package must already be installed
  var LInstalledVer := Database.InstalledVersion(LPackageId);
  if LInstalledVer = '' then
    raise Exception.CreateFmt(
        'Cannot update %s: the package is not installed. Run "blocks install %s" first.',
        [LPackageId, LPackageId]);
  var LInstalledSemVer := TSemVer.Parse(LInstalledVer);

  // Step 2 — Delphi version (resolved quietly; the delegated uninstall/install print it)
  var LSelectedProduct := GetWorkspaceProduct;

  // Step 3 — Determine the target version
  var LTargetVer: string;
  if AVersionConstraint <> '' then
  begin
    // Explicit @version/constraint: resolve to the best matching available version
    // (a downgrade is allowed too).
    var LResolved := TManifest.GetManifest(LPackageId, AVersionConstraint);
    try
      LTargetVer := LResolved.Version;
    finally
      LResolved.Free;
    end;
  end
  else
  begin
    // No version given: propose the highest release within the installed major.
    var LVersions := TManifest.GetVersions(LPackageId);
    var LMaxSameMajor: TSemVer;
    if not TSemVer.BestMatch(LVersions, IntToStr(LInstalledSemVer.Major) + '.*', LMaxSameMajor) then
      LMaxSameMajor := LInstalledSemVer;

    // Inform when a newer major exists, so the user can target it explicitly.
    var LMaxOverall: TSemVer;
    if TSemVer.BestMatch(LVersions, '*', LMaxOverall) and (LMaxOverall.Major > LInstalledSemVer.Major) then
      TConsole.WriteWarning(
          Format(
              'A newer major version is available: %s. Use "%s@%s" to target it.',
              [LMaxOverall.ToString, LPackageId, LMaxOverall.ToString]
          )
      );

    TConsole.WriteLine(Format('Installed: %s %s', [LPackageId, LInstalledVer]), clCyan);

    // Nothing newer within the installed major: don't prompt for a no-op update.
    if LMaxSameMajor <= LInstalledSemVer then
    begin
      TConsole.WriteLine(
          Format('Already at the latest version within major %d (%s).', [LInstalledSemVer.Major, LInstalledVer]),
          clGreen
      );
      TConsole.WriteLine;
      Exit;
    end;

    TConsole.WriteLine(Format('Latest within major %d: %s', [LInstalledSemVer.Major, LMaxSameMajor.ToString]), clCyan);

    if woSilent in AOptions then
      LTargetVer := LMaxSameMajor.ToString
    else
    begin
      TConsole.Write(Format('Update to %s? [Y to confirm / version / N to cancel]: ', [LMaxSameMajor.ToString]));
      var LInput := Trim(TConsole.ReadLine);
      if (LInput = '') or SameText(LInput, 'Y') then
        LTargetVer := LMaxSameMajor.ToString
      else if SameText(LInput, 'N') then
      begin
        TConsole.WriteLine('Cancelled.', clYellow);
        TConsole.WriteLine;
        Exit;
      end
      else
      begin
        // Treat the input as a manually typed version/constraint.
        var LResolved := TManifest.GetManifest(LPackageId, LInput);
        try
          LTargetVer := LResolved.Version;
        finally
          LResolved.Free;
        end;
      end;
    end;
  end;

  // Nothing to do when already at the target version.
  if TSemVer.Parse(LTargetVer) = LInstalledSemVer then
  begin
    TConsole.WriteLine(Format('Already at version %s.', [LInstalledVer]), clGreen);
    TConsole.WriteLine;
    Exit;
  end;
  TConsole.WriteLine;

  var LNewManifest := TManifest.GetManifest(LPackageId, LTargetVer);
  try
    // Step 4 — Compatibility checks (collect every problem before deciding)
    var LProblems: TArray<string> := [];

    // Downward: dependencies required by the new version. A missing dependency is
    // fine (it will be installed); a present-but-incompatible one is a problem.
    for var LDep in LNewManifest.Dependencies do
    begin
      var LDepInstalled := Database.InstalledVersion(LDep.Key);
      if LDepInstalled = '' then
        Continue;
      var LDepSemVer: TSemVer;
      if TSemVer.TryParse(LDepInstalled, LDepSemVer) and not LDepSemVer.MatchesConstraint(LDep.Value) then
        LProblems :=
            LProblems + [Format('  dependency %s %s does not satisfy %s', [LDep.Key, LDepInstalled, LDep.Value])];
    end;

    // Upward: installed packages that depend on this one and whose constraint the
    // target version would no longer satisfy.
    var LTargetSemVer := TSemVer.Parse(LTargetVer);
    for var LDependent in FindDependents(LPackageId) do
    begin
      var LConstraint: string;
      if Database.Packages[LDependent].Dependencies.TryGetValue(LPackageId, LConstraint)
          and not LTargetSemVer.MatchesConstraint(LConstraint) then
        LProblems :=
            LProblems
                + [
                    Format(
                        '  %s requires %s %s (not satisfied by %s)',
                        [LDependent, LPackageId, LConstraint, LTargetVer]
                    )];
    end;

    if Length(LProblems) > 0 then
    begin
      TConsole.WriteWarning(Format('Cannot update %s to %s — compatibility problems:', [LPackageId, LTargetVer]));
      for var LProblem in LProblems do
        TConsole.WriteLine(LProblem, clYellow);
      TConsole.WriteLine;
      TConsole.WriteLine('Resolve them first (uninstall or update the packages listed above), then retry.', clYellow);
      TConsole.WriteLine;
      Exit;
    end;

    // Step 5 — Make sure the new version targets the selected Delphi version.
    if not LNewManifest.IsProductSupported(LSelectedProduct.VersionName) then
      raise Exception
          .CreateFmt('No compatible package found for "%s". Delphi version too old?', [LSelectedProduct.DisplayName]);

    TConsole.WriteLine(Format('Updating %s: %s -> %s', [LPackageId, LInstalledVer, LTargetVer]), clWhite);
    TConsole.WriteLine;

    // Step 6 — Remove the currently installed version first. A plain in-place
    // rebuild would leave residues behind: version-suffixed artifacts
    // (bpl/dcp/rsm), the IDE design-time registration and the DCU folder of the
    // old version. Uninstalling (forced, so the dependents warning is skipped)
    // gives a clean slate; the dependents are recompiled below.
    Uninstall(LPackageId, [woForce]);

    // Step 7 — Install the new version. Its missing dependencies are downloaded and
    // already-compatible ones are skipped by the install gate; overwrite stays off
    // so dependencies are not needlessly re-downloaded. The checks above guarantee
    // there are no version conflicts, so no force is needed. Only woSilent is carried over.
    // The package itself was installed by Blocks, so the external-installation check
    // is skipped for it (new dependencies are still checked).
    Install(LPackageId, LTargetVer, AOptions * [woSilent] + [woSkipExternalCheck]);

    // Step 8 — Recompile every dependent (direct and transitive) so their DCUs are
    // rebuilt against the new version (in Delphi DCUs are tied to the version they
    // were compiled with). The list is in topological order, so a package is rebuilt
    // after the dependencies it requires. No compatibility check is needed here: the
    // checks above already passed, and recompiling never changes a package's version.
    var LDependents := FindAllDependents(LPackageId);
    if Length(LDependents) > 0 then
    begin
      TConsole.WriteLine(Format('Recompiling dependents: %s', [string.Join(', ', LDependents)]), clCyan);
      TConsole.WriteLine;
      for var LDependent in LDependents do
      begin
        var LDependentManifest := TManifest.GetManifest(LDependent, Database.InstalledVersion(LDependent));
        try
          BuildAndRegisterPackage(LDependentManifest, LSelectedProduct, [woBuildOnly] + (AOptions * [woSilent]));
        finally
          LDependentManifest.Free;
        end;
      end;
    end;

    TConsole.WriteLine;
    TConsole.WriteLine('============================================', clGreen);
    TConsole.WriteLine(Format('  Updated: %s %s -> %s', [LPackageId, LInstalledVer, LTargetVer]), clGreen);
    TConsole.WriteLine('============================================', clGreen);
    TConsole.WriteLine;
  finally
    LNewManifest.Free;
  end;
end;

class procedure TWorkspace.UpdateRepositoryCache(const AWorkDir: string);
begin
  var RepoDir := TPath.Combine(GetBlocksDir, 'repository');
  if not TDirectory.Exists(RepoDir) then
    raise Exception.Create('Repository not found.');

  RefreshRepository;

  var LProduct := Config.Product;
  if LProduct = '' then
    raise Exception.Create('No Delphi version configured. Run "blocks init /product <version>" first.');
  var LSelectedProduct := TProduct.Find(LProduct, Config.RegistryKey);
  LSelectedProduct.CheckEnvironment(AWorkDir);

  Database.TouchRepository;

  if Config.UpdateDCPSearchPath then
    LSelectedProduct.CheckDCPPath(AWorkDir);
end;

end.
