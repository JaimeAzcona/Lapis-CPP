// SPDX-License-Identifier: GPL-2.0-or-later
program LapisIDE;

{$mode delphi}{$H+}

uses Interfaces, Forms, Version, LclMain, SpiderWorker;

begin
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := LAPIS + ' ' + LAPIS_VERSION;
  Application.CreateForm(TMainForm, MainForm);
  Application.Run;
  // The close query has detached the canvas. Reap its cancelled worker
  // after the UI loop, before the process finalizes the Pascal runtime.
  if Application.MainForm is TMainForm then TMainForm(Application.MainForm).ReleaseSpiderweb;
  TSpiderWorker.WaitForShutdown;
end.
