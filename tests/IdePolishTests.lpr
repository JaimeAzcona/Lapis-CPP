// SPDX-License-Identifier: GPL-2.0-or-later
program IdePolishTests;
{$mode delphi}{$H+}

uses Interfaces, Forms, ConsoleTestRunner,
  IdePolishGitTests, IdePolishTerminalTests, IdePolishThemeTests, IdePolishOptionsTests,
  IdePolishBuildTests, IdePolishProjectTests, IdePolishDocumentTests,
  IdePolishNativeTests, IdePolishSearchTests, IdePolishFormatTests,
  IdePolishDebugTests, IdePolishPackageTests;

var Runner: TTestRunner;
begin
  // The compiler fixture uses this executable for the two discovery probes.
  if ParamStr(1) = '-dumpmachine' then begin WriteLn('x86_64-test'); Halt(0) end;
  if ParamStr(1) = '-dumpversion' then begin WriteLn('1'); Halt(0) end;
  // The project-switch fixture creates the real main form. Match Lapis.lpr.
  Forms.Application.Scaled := True;
  Forms.Application.Initialize;
  Runner := TTestRunner.Create(nil);
  try
    Runner.Initialize;
    Runner.Run;
  finally Runner.Free end;
end.
