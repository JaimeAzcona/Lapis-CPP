// SPDX-License-Identifier: GPL-2.0-or-later
program LapisIDE;

{$mode delphi}{$H+}

uses Interfaces, Forms, SysUtils, Version, LclMain;

begin
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := LAPIS + ' ' + LAPIS_VERSION;
  Application.CreateForm(TMainForm, MainForm);
  Application.Run;
end.
