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
unit Blocks.Tests.PackageId;

interface

uses
  System.SysUtils,
  System.IOUtils,
  DUnitX.TestFramework;

type
  [TestFixture]
  TPackageIdSplitTest = class(TObject)
  public
    [Test]
    [TestCase('TwoParts', 'owner.pkg,owner,pkg')]
    [TestCase('ThreeParts', 'GDK.Markdown4D.Core,GDK,Markdown4D.Core')]
    [TestCase('FourParts', 'VSoft.System.Console.Extra,VSoft,System.Console.Extra')]
    procedure TestSplitOnFirstDot(const AId, AVendor, AName: string);
    [Test]
    [TestCase('NoDot', 'ownerpkg')]
    [TestCase('EmptyVendor', '.pkg')]
    [TestCase('EmptyName', 'owner.')]
    [TestCase('Empty', '')]
    procedure TestInvalidId(const AId: string);
    [Test]
    procedure TestManifestPathWithMultiDotId;
    [Test]
    procedure TestManifestPathRaisesOnInvalidId;
  end;

  [TestFixture]
  TDatabaseIdCaseTest = class(TObject)
  private
    FBlocksDir: string;
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    [Test]
    procedure TestLookupIsCaseInsensitive;
    [Test]
    procedure TestUpdateWithOtherCaseReplacesEntry;
    [Test]
    procedure TestRemoveIsCaseInsensitive;
    [Test]
    procedure TestReloadKeepsCaseInsensitiveLookup;
    [Test]
    procedure TestSourceIsSavedAndReloaded;
    [Test]
    procedure TestMissingSourceLoadsAsEmpty;
  end;

implementation

uses
  Blocks.Model.Manifest,
  Blocks.Model.Database;

{ TPackageIdSplitTest }

procedure TPackageIdSplitTest.TestSplitOnFirstDot(const AId, AVendor, AName: string);
var
  LVendor, LName: string;
begin
  Assert.IsTrue(TManifest.TrySplitId(AId, LVendor, LName));
  Assert.AreEqual(AVendor, LVendor);
  Assert.AreEqual(AName, LName);
end;

procedure TPackageIdSplitTest.TestInvalidId(const AId: string);
var
  LVendor, LName: string;
begin
  Assert.IsFalse(TManifest.TrySplitId(AId, LVendor, LName));
end;

procedure TPackageIdSplitTest.TestManifestPathWithMultiDotId;
begin
  var LPath := TManifest.GetManifestPath('C:\ws', 'GDK.Markdown4D.Core', '1.0.0');
  Assert.AreEqual('C:\ws\.blocks\repository\GDK\Markdown4D.Core\1.0.0', LPath);
end;

procedure TPackageIdSplitTest.TestManifestPathRaisesOnInvalidId;
begin
  Assert.WillRaise(procedure begin TManifest.GetManifestPath('C:\ws', 'nodot', '1.0.0'); end, Exception);
end;

{ TDatabaseIdCaseTest }

procedure TDatabaseIdCaseTest.Setup;
begin
  FBlocksDir := TPath.Combine(TPath.GetTempPath, 'blocks-tests-' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(FBlocksDir);
end;

procedure TDatabaseIdCaseTest.TearDown;
begin
  if TDirectory.Exists(FBlocksDir) then
    TDirectory.Delete(FBlocksDir, True);
end;

procedure TDatabaseIdCaseTest.TestLookupIsCaseInsensitive;
begin
  var LDatabase := TDatabase.Create(FBlocksDir);
  try
    LDatabase.Update('TaurusTLS_Developers.TaurusTLS', '1.0.11', nil);
    Assert.IsTrue(LDatabase.IsInstalled('taurustls_developers.taurustls'));
    Assert.AreEqual('1.0.11', LDatabase.InstalledVersion('TAURUSTLS_DEVELOPERS.TAURUSTLS'));
  finally
    LDatabase.Free;
  end;
end;

procedure TDatabaseIdCaseTest.TestUpdateWithOtherCaseReplacesEntry;
begin
  var LDatabase := TDatabase.Create(FBlocksDir);
  try
    LDatabase.Update('owner.pkg', '1.0.0', nil);
    LDatabase.Update('Owner.Pkg', '2.0.0', nil);

    Assert.AreEqual(1, LDatabase.Packages.Count);
    var LEntries := LDatabase.ListEntries;
    Assert.AreEqual(1, Length(LEntries));
    Assert.AreEqual('Owner.Pkg@2.0.0', LEntries[0], 'the entry takes the case of the last update');
  finally
    LDatabase.Free;
  end;
end;

procedure TDatabaseIdCaseTest.TestRemoveIsCaseInsensitive;
begin
  var LDatabase := TDatabase.Create(FBlocksDir);
  try
    LDatabase.Update('Owner.Pkg', '1.0.0', nil);
    LDatabase.RemoveEntry('owner.pkg');
    Assert.IsFalse(LDatabase.IsInstalled('Owner.Pkg'));
  finally
    LDatabase.Free;
  end;
end;

procedure TDatabaseIdCaseTest.TestReloadKeepsCaseInsensitiveLookup;
begin
  var LDatabase := TDatabase.Create(FBlocksDir);
  try
    LDatabase.Update('GDK.Markdown4D.Core', '1.2.3', nil);
  finally
    LDatabase.Free;
  end;

  LDatabase := TDatabase.Create(FBlocksDir);
  try
    LDatabase.Load;
    Assert.AreEqual('1.2.3', LDatabase.InstalledVersion('gdk.markdown4d.core'));
    Assert.AreEqual('GDK.Markdown4D.Core@1.2.3', LDatabase.ListEntries[0]);
  finally
    LDatabase.Free;
  end;
end;

procedure TDatabaseIdCaseTest.TestSourceIsSavedAndReloaded;
begin
  var LSource := TPackageSource.Create;
  try
    LSource.SourceType := TPackageSource.SourceTypeBlocks;
    LSource.Url := 'https://github.com/owner/repo';
    var LDatabase := TDatabase.Create(FBlocksDir);
    try
      LDatabase.Update('owner.pkg', '1.0.0', nil, LSource);
    finally
      LDatabase.Free;
    end;
  finally
    LSource.Free;
  end;

  var LDatabase := TDatabase.Create(FBlocksDir);
  try
    LDatabase.Load;
    var LEntry := LDatabase.Packages['owner.pkg'];
    Assert.AreEqual(TPackageSource.SourceTypeBlocks, LEntry.Source.SourceType);
    Assert.AreEqual('https://github.com/owner/repo', LEntry.Source.Url);
  finally
    LDatabase.Free;
  end;
end;

procedure TDatabaseIdCaseTest.TestMissingSourceLoadsAsEmpty;
const
  // A database written before the "source" field existed.
  LegacyDatabase =
      '{"$schema": "https://delphi-blocks.dev/schema/database.v1.json",'
          + ' "packages": {"owner.pkg": {"id": "owner.pkg", "version": "1.0.0"}}}';
begin
  TFile.WriteAllText(TPath.Combine(FBlocksDir, 'database.json'), LegacyDatabase);
  var LDatabase := TDatabase.Create(FBlocksDir);
  try
    LDatabase.Load;
    Assert.AreEqual('1.0.0', LDatabase.InstalledVersion('owner.pkg'));
    Assert.IsTrue(LDatabase.Packages['owner.pkg'].Source.IsEmpty);
  finally
    LDatabase.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TPackageIdSplitTest);
  TDUnitX.RegisterTestFixture(TDatabaseIdCaseTest);

end.
