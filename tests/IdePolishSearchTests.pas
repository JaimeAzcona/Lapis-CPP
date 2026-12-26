// SPDX-License-Identifier: GPL-2.0-or-later
unit IdePolishSearchTests;
{$mode delphi}{$H+}

interface

uses Classes, Forms, SynEdit, LclSearch, fpcunit, testregistry;

type
  TPolishSearchTests = class(TTestCase)
  private
    Host: TForm;
    Ed: TSynEdit;
    S: TSearchSettings;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure EmptySelectionCannotReplaceGlobally;
    procedure ReplaceOnlyWithinSelection;
    procedure MissingReplacementKeepsSelection;
  end;

implementation

uses SysUtils;

procedure TPolishSearchTests.SetUp;
begin
  Host := TForm.CreateNew(nil);
  Ed := TSynEdit.Create(Host);
  Ed.Parent := Host;
  Ed.Text := 'foo foo';
  Ed.LogicalCaretXY := Point(1, 1);
  Ed.Modified := False;
  S := Default(TSearchSettings);
  S.Find := 'foo';
  S.Replace := 'x';
end;

procedure TPolishSearchTests.TearDown;
begin
  Host.Free;
end;

procedure TPolishSearchTests.EmptySelectionCannotReplaceGlobally;
var Refused: Boolean;
begin
  S.SelectedOnly := True;
  S.EntireScope := True;
  AssertFalse(Ed.SelAvail);
  Refused := False;
  try RunSearch(Ed, S, True, True)
  except on E: Exception do Refused := Pos('select', LowerCase(E.Message)) > 0 end;
  AssertEquals('No selection must never widen the scope', 'foo foo', Ed.Lines[0]);
  AssertFalse(Ed.Modified);
  AssertTrue('Explain that this scope needs a selection', Refused);
end;

procedure TPolishSearchTests.ReplaceOnlyWithinSelection;
begin
  S.SelectedOnly := True;
  S.EntireScope := True;
  Ed.BlockBegin := Point(5, 1);
  Ed.BlockEnd := Point(8, 1);
  AssertEquals(1, RunSearch(Ed, S, True, True));
  AssertEquals('foo x', Ed.Lines[0]);
  Ed.Undo;
  AssertEquals('foo foo', Ed.Lines[0]);
end;

procedure TPolishSearchTests.MissingReplacementKeepsSelection;
  procedure CheckDirection(Backward: Boolean; CaretX: Integer);
  begin
    S.Backward := Backward;
    Ed.LogicalCaretXY := Point(CaretX, 1);
    Ed.BlockBegin := Point(1, 1);
    Ed.BlockEnd := Point(4, 1);
    AssertEquals('Initial caret', CaretX, Ed.LogicalCaretXY.X);
    AssertEquals(0, RunSearch(Ed, S, True, False));
    AssertEquals('Caret after a failed replace', CaretX, Ed.LogicalCaretXY.X);
    AssertEquals(1, Ed.BlockBegin.X);
    AssertEquals(4, Ed.BlockEnd.X);
    AssertEquals('foo', Ed.SelText);
    AssertFalse(Ed.Modified);
  end;
begin
  S.Find := 'absent';
  CheckDirection(False, 4);
  CheckDirection(True, 1);
end;

initialization
  RegisterTest(TPolishSearchTests);
end.
