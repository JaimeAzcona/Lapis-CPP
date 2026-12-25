// SPDX-License-Identifier: GPL-2.0-or-later
program IdePolishTests;
{$mode delphi}{$H+}

uses Interfaces, Forms, ConsoleTestRunner,
  IdePolishGitTests, IdePolishTerminalTests, IdePolishThemeTests;

var Runner: TTestRunner;
begin
  Forms.Application.Initialize;
  Runner := TTestRunner.Create(nil);
  try
    Runner.Initialize;
    Runner.Run;
  finally Runner.Free end;
end.
