// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishGitTests;

{$mode delphi}{$H+}

interface

uses fpcunit, testregistry;

type
  TGitPolishTests = class(TTestCase)
  published
    procedure FailedPublishCanBeRetried;
    procedure CancelledPublishDoesNotEnablePull;
    procedure HunkHeadingCannotRenumberDiff;
    procedure CombinedDiffKeepsResultRange;
    procedure StatusSkipsHeadersAndConsumesRenameSource;
  end;

implementation

uses SysUtils, GitDialogs, GitPanel;

procedure TGitPolishTests.FailedPublishCanBeRetried;
var Tracking: TGitTracking;
begin
  Tracking := Default(TGitTracking);
  Tracking.Pending := 'origin/main';
  Tracking.Finish(1, False);
  AssertEquals('', Tracking.Upstream);
  AssertEquals('', Tracking.Pending);
  Tracking.Finish(0, False); // an intervening fetch
  AssertEquals('', Tracking.Upstream);
  Tracking.Pending := 'other/main';
  Tracking.Finish(0, False);
  AssertEquals('other/main', Tracking.Upstream);
  AssertEquals('', Tracking.Pending);
  Tracking.Finish(1, False); // a subsequent pull fails
  AssertEquals('other/main', Tracking.Upstream);
end;

procedure TGitPolishTests.CancelledPublishDoesNotEnablePull;
var Tracking: TGitTracking;
begin
  Tracking := Default(TGitTracking);
  Tracking.Pending := 'origin/main';
  Tracking.Finish(0, True);
  AssertEquals('', Tracking.Upstream);
  AssertEquals('', Tracking.Pending);
end;

procedure TGitPolishTests.HunkHeadingCannotRenumberDiff;
var Lines: TArray<TDiffLine>;
begin
  Lines := ParseDiffLines('@@ -8,2 +12,2 @@ int offset = +999'#13#10 +
    '-old'#13#10'+new'#13#10' context'#13#10);
  AssertEquals(4, Length(Lines));
  AssertEquals(8, Lines[1].OldNo);
  AssertEquals(12, Lines[2].NewNo);
  AssertEquals(9, Lines[3].OldNo);
  AssertEquals(13, Lines[3].NewNo);
end;

procedure TGitPolishTests.CombinedDiffKeepsResultRange;
var Lines: TArray<TDiffLine>;
begin
  Lines := ParseDiffLines('@@@ -2 -4 +6 @@@ int n = a + b'#10'++added');
  AssertEquals(2, Length(Lines));
  AssertEquals(6, Lines[1].NewNo);
  AssertEquals(0, Lines[1].OldNo);
end;

procedure TGitPolishTests.StatusSkipsHeadersAndConsumesRenameSource;
var Status: TGitStatus;
begin
  Status := Default(TGitStatus);
  AssertTrue(ParseGitStatus('# branch.head main'#0'# branch.upstream origin/main'#0 +
    '# branch.ab +2 -1'#0'2 R. N... 100644 100644 100644 abc abc R100 new file'#0 +
    'old file'#0'? untracked'#0, Status));
  AssertEquals(2, Length(Status.Entries));
  AssertEquals('new file', Status.Entries[0].Path);
  AssertEquals('old file', Status.Entries[0].OrigPath);
  AssertTrue(Status.Entries[1].Untracked);
  AssertEquals('origin/main', Status.Upstream);
  AssertEquals(2, Status.Ahead);
  AssertEquals(1, Status.Behind);
  AssertTrue(ParseGitStatus('# branch.head other'#0, Status));
  AssertEquals(0, Length(Status.Entries));
  AssertEquals('', Status.Upstream);
  AssertEquals(0, Status.Ahead);
  AssertEquals(0, Status.Behind);
end;

initialization
  RegisterTest(TGitPolishTests);
end.
