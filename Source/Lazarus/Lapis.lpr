// SPDX-License-Identifier: GPL-2.0-or-later
program LapisIDE;

{$mode delphi}{$H+}

uses Interfaces, Forms, Version, LclMain, SpiderWorker
  {$IFDEF SPIDER_MEMORY_AUDIT}, SpiderMemoryTrace{$ENDIF};

begin
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := LAPIS + ' ' + LAPIS_VERSION;
  Application.CreateForm(TMainForm, MainForm);
  {$IFDEF SPIDER_MEMORY_AUDIT}TraceSpiderMemory('form_ready', MainForm.Handle); TraceUiMessages;{$ENDIF}
  Application.Run;
  // The close query has detached the canvas. Reap its cancelled worker
  // after the UI loop, before the process finalizes the Pascal runtime.
  if Application.MainForm is TMainForm then TMainForm(Application.MainForm).ReleaseSpiderweb;
  TSpiderWorker.WaitForShutdown;
  {$IFDEF SPIDER_MEMORY_AUDIT}
  TraceSpiderMemory('shutdown_drained');
  TraceInputCounts;
  TraceRetainedSpiderBitmap('bitmap_at_shutdown');
  {$ENDIF}
end.
