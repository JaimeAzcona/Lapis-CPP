// SPDX-License-Identifier: GPL-2.0-or-later
// How long a reply for the editor takes behind a burst of notifications that wait
// for the UI thread. For a comparison build it twice, with the other version of
// Source/LspClient.pas first in the unit path. Run it on a hidden desktop:
//
//   BurstBench [messages 900] [rounds 200] [us per message 200] [us per painting 1000]
//
// Prints median, p95 and maximum in ms, without and with a window that always needs
// painting, and how often that was painted. Only a quiet computer gives useful numbers.
program BurstBench;

{$mode delphi}{$H+}

uses Interfaces, Windows, Messages, SysUtils, Classes, Generics.Collections, fpjson, FpcJsonAccess, LspClient, TransportPeer;

type
  TBench = class
    Client: TLspClient;
    Notes: Integer;
    Done: Boolean;
    procedure Noted(const Method: String; Params: TJSONValue);
    procedure Replied(Value: TJSONValue; const Failure: String);
    procedure Loop;
    procedure Run(Always: Boolean);
  end;

var
  Rate: Int64;
  Wnd: HWND;
  Painting: Boolean;
  Paints, Messages_, Rounds, NoteUs, PaintUs: Integer;

function Clock: Int64;
begin
  QueryPerformanceCounter(Result);
end;

procedure Work(Us: Integer);
var Till: Int64;
begin
  Till := Clock + Us * Rate div 1000000;
  while Clock < Till do;
end;

function Proc(W: HWND; Msg: UINT; A: WPARAM; B: LPARAM): LRESULT; stdcall;
var P: TPaintStruct;
begin
  if Msg <> WM_PAINT then Exit(DefWindowProc(W, Msg, A, B));
  BeginPaint(W, P);
  EndPaint(W, P);
  if Painting then begin
    Inc(Paints);
    Work(PaintUs);
    InvalidateRect(W, nil, False);
  end;
  Result := 0;
end;

procedure TBench.Noted(const Method: String; Params: TJSONValue);
begin
  Inc(Notes);
  Work(NoteUs);
end;

procedure TBench.Replied(Value: TJSONValue; const Failure: String);
begin
  Done := True;
end;

procedure TBench.Loop;
var M: TMsg; T: QWord;
begin
  T := GetTickCount64 + 30000;
  while not Done do begin
    if GetTickCount64 > T then raise Exception.Create('no reply');
    CheckSynchronize;
    if PeekMessage(M, 0, 0, 0, PM_REMOVE) then DispatchMessage(M)
    else if not Done then MsgWaitForMultipleObjects(0, nil, False, 10, QS_ALLINPUT);
  end;
end;

procedure TBench.Run(Always: Boolean);
var I: Integer; T: Int64; Taken: TList<Int64>;
  function Ms(Part: Double): Double;
  begin Result := Taken[Round((Taken.Count - 1) * Part)] * 1000 / Rate end;
begin
  Taken := TList<Int64>.Create;
  try
    Paints := 0;
    for I := 1 to Rounds do begin
      Painting := False;
      Notes := 0;
      Client.Notify('t/burst', TJSONObject.Create(['count', Messages_, 'text', '{"method":"n","params":[]}']));
      while Client.Load.InboxCount < Messages_ do Sleep(1);
      Painting := Always;
      if Always then InvalidateRect(Wnd, nil, False);
      Done := False;
      T := Clock;
      Client.Request('t/sync', nil, Replied);
      Loop;
      Taken.Add(Clock - T);
      if Notes <> Messages_ then raise Exception.CreateFmt('the reply came after %d messages', [Notes]);
    end;
    Painting := False;
    Taken.Sort;
    WriteLn(Format('painting %d  median %.2f  p95 %.2f  max %.2f ms  painted %.1f times a round',
      [Ord(Always), Ms(0.5), Ms(0.95), Ms(1), Paints / Rounds]));
  finally Taken.Free end;
end;

var
  C: TWndClass;
  B: TBench;
  Error: String;
begin
  if ParamStr(1) = '--transport-peer' then begin RunTransportPeer; Halt(0) end;
  Messages_ := StrToIntDef(ParamStr(1), 900);
  Rounds := StrToIntDef(ParamStr(2), 200);
  NoteUs := StrToIntDef(ParamStr(3), 200);
  PaintUs := StrToIntDef(ParamStr(4), 1000);
  // More would never wait together.
  if (Messages_ < 1) or (Messages_ > 1000) or (Rounds < 1) then Halt(2);
  QueryPerformanceFrequency(Rate);
  C := Default(TWndClass);
  C.lpfnWndProc := @Proc;
  C.hInstance := HInstance;
  C.lpszClassName := 'BurstBench';
  Windows.RegisterClass(C);
  Wnd := CreateWindowEx(WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW, 'BurstBench', '', WS_POPUP, 0, 0, 8, 8, 0, 0, HInstance, nil);
  ShowWindow(Wnd, SW_SHOWNOACTIVATE);
  B := TBench.Create;
  B.Client := TLspClient.Create;
  B.Client.OnNotification := B.Noted;
  if not B.Client.Start(ParamStr(0), '--transport-peer', ExtractFilePath(ParamStr(0)), Error) then raise Exception.Create(Error);
  WriteLn(Format('%d messages of %d us, %d us per painting, %d rounds', [Messages_, NoteUs, PaintUs, Rounds]));
  B.Run(False);
  B.Run(True);
  B.Client.Free;
  B.Free;
end.
