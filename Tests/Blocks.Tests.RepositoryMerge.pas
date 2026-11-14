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
unit Blocks.Tests.RepositoryMerge;

interface

uses
  System.SysUtils,
  System.IOUtils,
  System.Generics.Collections,
  System.Generics.Defaults,
  DUnitX.TestFramework,
  Blocks.Model.Manifest;

type
  [TestFixture]
  TRepositoryMergeTest = class(TObject)
  private
    FRootDir: string;
    FSourceA: string;
    FSourceB: string;
    FTarget: string;
    FSources: TObjectDictionary<string, TPackageSource>;
    procedure AddVersion(const ASourceRepo, AVendor, AName, AVersion: string);
    function TargetVersions(const AVendor, AName: string): TArray<string>;
    procedure Merge(const ASourceRepo: string);
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure TestDistinctIdsAreAllMerged;
    [Test]
    procedure TestFirstSourceWinsAndVersionsDoNotMix;
    [Test]
    procedure TestIdMatchIsCaseInsensitive;
    [Test]
    procedure TestSourceIsRecordedPerId;
  end;

implementation

uses
  Blocks.Service.Workspace;

const
  SourceAName = 'C:\sources\a';
  SourceBName = 'https://github.com/owner/b';

{ TRepositoryMergeTest }

procedure TRepositoryMergeTest.Setup;
begin
  FRootDir := TPath.Combine(TPath.GetTempPath, 'blocks-merge-' + TGUID.NewGuid.ToString);
  FSourceA := TPath.Combine(FRootDir, 'a');
  FSourceB := TPath.Combine(FRootDir, 'b');
  FTarget := TPath.Combine(FRootDir, 'target');
  TDirectory.CreateDirectory(FSourceA);
  TDirectory.CreateDirectory(FSourceB);
  TDirectory.CreateDirectory(FTarget);
  FSources := TObjectDictionary<string, TPackageSource>.Create([doOwnsValues], TIStringComparer.Ordinal);
end;

procedure TRepositoryMergeTest.TearDown;
begin
  FSources.Free;
  if TDirectory.Exists(FRootDir) then
    TDirectory.Delete(FRootDir, True);
end;

procedure TRepositoryMergeTest.AddVersion(const ASourceRepo, AVendor, AName, AVersion: string);
begin
  var LDir := TPath.Combine([ASourceRepo, AVendor, AName, AVersion]);
  TDirectory.CreateDirectory(LDir);
  TFile.WriteAllText(TPath.Combine(LDir, AVendor + '.' + AName + '.manifest.json'), '{}');
end;

function TRepositoryMergeTest.TargetVersions(const AVendor, AName: string): TArray<string>;
begin
  Result := [];
  var LDir := TPath.Combine([FTarget, AVendor, AName]);
  if not TDirectory.Exists(LDir) then
    Exit;
  for var LVersionDir in TDirectory.GetDirectories(LDir) do
    Result := Result + [TPath.GetFileName(LVersionDir)];
  TArray.Sort<string>(Result);
end;

procedure TRepositoryMergeTest.Merge(const ASourceRepo: string);
begin
  var LName :=
      if ASourceRepo = FSourceA then SourceAName
      else SourceBName;
  TWorkspace.MergeRepositoryFolder(ASourceRepo, FTarget, LName, FSources);
end;

procedure TRepositoryMergeTest.TestDistinctIdsAreAllMerged;
begin
  AddVersion(FSourceA, 'owner', 'one', '1.0.0');
  AddVersion(FSourceB, 'owner', 'two', '2.0.0');

  Merge(FSourceA);
  Merge(FSourceB);

  Assert.AreEqual(2, FSources.Count);
  Assert.AreEqual(1, Length(TargetVersions('owner', 'one')));
  Assert.AreEqual(1, Length(TargetVersions('owner', 'two')));
end;

procedure TRepositoryMergeTest.TestFirstSourceWinsAndVersionsDoNotMix;
begin
  AddVersion(FSourceA, 'owner', 'pkg', '1.0.0');
  AddVersion(FSourceA, 'owner', 'pkg', '1.1.0');
  AddVersion(FSourceB, 'owner', 'pkg', '1.1.0');
  AddVersion(FSourceB, 'owner', 'pkg', '2.0.0');

  Merge(FSourceA);
  Merge(FSourceB);

  var LVersions := TargetVersions('owner', 'pkg');
  Assert.AreEqual(2, Length(LVersions), 'only the versions of the first source are kept');
  Assert.AreEqual('1.0.0', LVersions[0]);
  Assert.AreEqual('1.1.0', LVersions[1]);
end;

procedure TRepositoryMergeTest.TestIdMatchIsCaseInsensitive;
begin
  AddVersion(FSourceA, 'taurustls_developers', 'taurustls', '1.0.11.53');
  AddVersion(FSourceB, 'TaurusTLS_Developers', 'TaurusTLS', '1.0.11');

  Merge(FSourceA);
  Merge(FSourceB);

  Assert.AreEqual(1, FSources.Count);
  var LVersions := TargetVersions('taurustls_developers', 'taurustls');
  Assert.AreEqual(1, Length(LVersions));
  Assert.AreEqual('1.0.11.53', LVersions[0], 'the 1.0.11 of the second source must not be mixed in');
end;

procedure TRepositoryMergeTest.TestSourceIsRecordedPerId;
begin
  AddVersion(FSourceA, 'owner', 'one', '1.0.0');
  AddVersion(FSourceB, 'owner', 'one', '1.0.0');
  AddVersion(FSourceB, 'owner', 'two', '1.0.0');

  Merge(FSourceA);
  Merge(FSourceB);

  Assert.AreEqual(SourceAName, FSources['OWNER.ONE'].Url);
  Assert.AreEqual(SourceBName, FSources['owner.two'].Url);
  Assert.AreEqual(TPackageSource.SourceTypeBlocks, FSources['owner.two'].SourceType);
end;

initialization
  TDUnitX.RegisterTestFixture(TRepositoryMergeTest);

end.
