// SPDX-License-Identifier: GPL-2.0-or-later
// Delivery of waiting messages in turns, so that input, painting and timers are
// not held up, and the order that this must not change. Counts messages, not time.
// The window stands for the editor's. It opens on the hidden desktop of the tests.
unit TransportTurns;

{$mode delphi}{$H+}{$modeswitch nestedprocvars}

interface

procedure TestTurns;
procedure TestOrder;
procedure TestAlone;
procedure TestEnding;
procedure TestRests;
procedure TestVersion;
procedure TestWake;
procedure TestCrash;
procedure TestSpoiled;
procedure TestFreed;
procedure TestQuick;
procedure TestReturn;
procedure TestAgain;

implementation

uses Windows, Messages, SysUtils, Classes, Generics.Collections, Forms, Controls, ExtCtrls, fpjson, FpcJsonAccess, LspFrames, LspClient, LspSession, LspManager,
  TransportPeer, TransportKit;

const Many = 900; Note = '{"method":"n#","params":[]}';

type
  TDeed = (dNothing, dPump, dFree, dStop, dAsk, dPumpOften, dClose, dFreeInside, dExit, dRaise, dSlow);
  // allPaint: the window needs painting after each callback, so every delivery
  // has a reason to stop. noTimer: Windows gives none. loseTimer: the first one works.
  THow = (allFree, allPaint, noTimer, loseTimer);

  TSink = class
    Client: TLspClient;
    Quick: Boolean; // callbacks that take no time. Others take as long as a real one
    Deed: TDeed;
    How: THow;
    // Set by an exception of a message, until it is handled.
    Thrown: Boolean;
    Notes, Bad, After, Depth, Deepest, Exits, ExitAt, Replies, Early, Raised, Foreign: Integer;
    procedure Noted(const Method: String; Params: TJSONValue);
    procedure Done(Value: TJSONValue; const Failure: String);
    procedure Gone(Sender: TObject);
    procedure Failed(Sender: TObject; E: Exception);
    procedure Drop;
    // Until the count is reached. A count of 0: for so long.
    procedure Loop(Ms: Integer; Count: PInteger = nil; Value: Integer = 0);
    // The server has written so many messages, and none is delivered.
    function Hold(Count: Integer): Boolean;
    constructor Create(Kind: TDeed = dNothing);
    destructor Destroy; override;
  end;

  // The reader sticks in Receive until the gate opens.
  TStuckLane = class(TPlainLane, ILspSideLane)
    Gate: THandle;
    Inside: Boolean;
    procedure Receive(Id: Integer; const Text: ILspText);
  end;

var
  Wnd: HWND;
  Sink: TSink;
  PaintAt, TimerAt, Paints: Integer;
  Always: Boolean; // the window needs painting again as soon as it is painted
  PaintMs: Integer; // how long painting takes

// Turns end by time, so messages that take none would all come in the first one.
procedure Burn(Us: Integer = 200);
var Now, Till, Rate: Int64;
begin
  QueryPerformanceFrequency(Rate);
  QueryPerformanceCounter(Till);
  Inc(Till, Us * Rate div 1000000);
  repeat QueryPerformanceCounter(Now) until Now >= Till;
end;

function Proc(W: HWND; Msg: UINT; A: WPARAM; B: LPARAM): LRESULT; stdcall;
var P: TPaintStruct;
begin
  Result := 0;
  case Msg of
    WM_PAINT: begin
      BeginPaint(W, P);
      EndPaint(W, P);
      Inc(Paints);
      Burn(PaintMs * 1000);
      if Always then InvalidateRect(W, nil, False);
      if (Sink <> nil) and (PaintAt < 0) then PaintAt := Sink.Notes;
    end;
    WM_USER: Abort;
    WM_TIMER: if (Sink <> nil) and (TimerAt < 0) then TimerAt := Sink.Notes;
  else Result := DefWindowProc(W, Msg, A, B);
  end;
end;

procedure OpenWindow;
var C: TWndClass; M: TMsg;
begin
  C := Default(TWndClass);
  C.lpfnWndProc := @Proc;
  C.hInstance := HInstance;
  C.lpszClassName := 'TransportTurns';
  Windows.RegisterClass(C);
  Wnd := CreateWindowEx(WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW, 'TransportTurns', '', WS_POPUP, 0, 0, 8, 8, 0, 0, HInstance, nil);
  ShowWindow(Wnd, SW_SHOWNOACTIVATE);
  while PeekMessage(M, 0, 0, 0, PM_REMOVE) do DispatchMessage(M);
end;

procedure TStuckLane.Receive(Id: Integer; const Text: ILspText);
begin
  Inside := True;
  WaitForSingleObject(Gate, 30000);
end;

constructor TSink.Create(Kind: TDeed);
var Error: String;
begin
  Deed := Kind;
  Client := TLspClient.Create;
  Client.OnNotification := Noted;
  Client.OnExit := Gone;
  Application.OnException := Failed;
  if not Client.Start(ParamStr(0), '--transport-peer', ExtractFilePath(ParamStr(0)), Error) then raise Exception.Create(Error);
  Client.Request('t/sync', nil, Done);
  Loop(10000, @Replies, 1);
  Replies := 0;
  Early := 0;
  Sink := Self;
end;

destructor TSink.Destroy;
begin
  Sink := nil;
  Application.OnException := nil;
  Client.Free;
  inherited;
end;

procedure TSink.Drop;
begin
  Client.Free;
  Client := nil;
end;

procedure TSink.Failed(Sender: TObject; E: Exception);
begin
  if (E.Message = 'late') and Thrown then Inc(Raised) else Inc(Foreign);
  Thrown := False;
end;

procedure TSink.Done(Value: TJSONValue; const Failure: String);
begin
  Inc(Replies);
  if Notes < Many then Inc(Early);
end;

procedure TSink.Gone(Sender: TObject);
begin
  Inc(Exits);
  ExitAt := Notes;
end;

procedure TSink.Loop(Ms: Integer; Count: PInteger; Value: Integer);
var M: TMsg; T: QWord;
begin
  T := GetTickCount64 + QWord(Ms);
  while (GetTickCount64 < T) and ((Count = nil) or (Count^ < Value)) do begin
    try CheckSynchronize except on E: Exception do Failed(nil, E) end;
    if not PeekMessage(M, 0, 0, 0, PM_REMOVE) then MsgWaitForMultipleObjects(0, nil, False, 10, QS_ALLINPUT)
    else try
      DispatchMessage(M);
    except
      // Out of a timer's procedure it would depend on Windows whether it gets here.
      on E: Exception do if M.message = WM_TIMER then Inc(Foreign) else Failed(nil, E);
    end;
  end;
end;

function TSink.Hold(Count: Integer): Boolean;
var T: QWord;
begin
  T := GetTickCount64 + 10000;
  while (Client.Load.InboxCount < Count) and (GetTickCount64 < T) do Sleep(2);
  Result := (Client.Load.InboxCount >= Count) and (Notes = 0);
end;

procedure TSink.Noted(const Method: String; Params: TJSONValue);
begin
  Inc(Notes);
  if not Quick then Burn;
  if (Client = nil) or Thrown then Inc(After);
  if Method <> Format('n%.6d', [Notes]) then Inc(Bad);
  Inc(Depth);
  if Depth > Deepest then Deepest := Depth;
  if How <> allFree then InvalidateRect(Wnd, nil, False);
  if (How = loseTimer) and (Notes = 200) then LspLateMs := 0;
  try
    case Deed of
      dPump: if Notes = 10 then Loop(20000, @Notes, Many);
      dFree: if Notes = 300 then Drop;
      dStop: if Notes = 300 then Client.Stop(100);
      dAsk: if Notes mod 100 = 0 then Client.Request('t/sync', nil, Done);
      dPumpOften: if Notes mod 25 = 0 then Loop(1);
      dClose: if Notes = 300 then Client.BeginClose;
      dFreeInside: if Notes = 10 then Loop(20000, @Notes, 400) else if Notes = 400 then Drop;
      dSlow: Sleep(20);
      dRaise: if Notes mod 100 = 0 then begin
        Thrown := True;
        raise Exception.Create('late');
      end;
    end;
  finally Dec(Depth) end;
end;

{ Turns }

procedure TestTurns;
var S: TSink; Late: Integer;
begin
  OpenWindow;
  S := TSink.Create;
  try
    S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
    S.Client.Request('t/sync', nil, S.Done);
    Keep(S.Hold(Many + 1), 'all messages wait');
    PaintAt := -1;
    TimerAt := -1;
    Always := False;
    InvalidateRect(Wnd, nil, False);
    SetTimer(Wnd, 1, 10, nil);
    Sleep(40);
    S.Loop(20000, @S.Replies, 1);
    KillTimer(Wnd, 1);
    Late := S.Client.Load.Late;
    Must((PaintAt >= 0) and (PaintAt <= 64), Format('the window is painted after %d of %d messages', [PaintAt, Many]));
    Must((TimerAt >= 0) and (TimerAt < Many), Format('a timer that was due comes after %d', [TimerAt]));
    Keep((S.Notes = Many) and (S.Bad = 0) and (S.Early = 0), 'all come in order, the reply behind them last');
    Must(Late > 0, Format('%d of them by the timer', [Late]));

    S.Notes := 0;
    S.Replies := 0;
    S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
    S.Client.Request('t/sync', nil, S.Done);
    S.Hold(Many + 1);
    Paints := 0;
    Always := True;
    InvalidateRect(Wnd, nil, False);
    S.Loop(20000, @S.Replies, 1);
    Always := False;
    Keep((S.Notes = Many) and (S.Replies = 1) and (S.Bad = 0) and (S.Early = 0), Format('%d come while a window always needs painting', [S.Notes]));
    Must(Paints >= Many div 64, Format('and it is painted %d times meanwhile', [Paints]));
  finally S.Free end;
end;

{ Order }

procedure TestOrder;
const
  Title: array[TDeed] of String = ('a plain burst', 'a message loop in callback 10', 'Free in callback 300', 'Stop in callback 300',
    'requests from callbacks', 'short message loops', 'BeginClose in callback 300', 'Free inside a nested loop', 'the end behind the burst', 'exceptions', '');
  Under: array[THow] of String = ('nothing else waits', 'painting always waits', 'and there is no timer', 'and the timer is lost');
var S: TSink; Deed: TDeed; How: THow; Want: Integer; Ok: Boolean; Was: Cardinal; Late, Early: Integer;
begin
  OpenWindow;
  Was := LspLateMs;
  for Deed := Low(Deed) to dRaise do for How := Low(How) to High(How) do begin
    LspLateMs := Was;
    S := TSink.Create(Deed);
    try
      S.How := How;
      if How = noTimer then LspLateMs := 0;
      if Deed = dFreeInside then Want := 400 else if Deed in [dFree, dStop, dClose] then Want := 300 else Want := Many;
      S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
      if Deed = dExit then S.Client.Notify('exit', nil) else S.Client.Request('t/sync', nil, S.Done);
      Ok := S.Hold(Many);
      Early := S.Client.Load.Late; // from the start, right behind the turn of the case before
      if How <> allFree then InvalidateRect(Wnd, nil, False);
      case Deed of
        dExit: S.Loop(20000, @S.Exits, 1);
        dAsk: S.Loop(20000, @S.Replies, 10);
        dNothing, dPump, dPumpOften, dRaise: S.Loop(20000, @S.Replies, 1);
      else S.Loop(20000, @S.Notes, Want);
      end;
      Late := -1;
      if S.Client <> nil then Late := S.Client.Load.Late - Early;
      S.Loop(60);
      Ok := Ok and (S.Notes = Want) and (S.Bad + S.After + S.Early + S.Foreign = 0);
      case Deed of
        dExit: Ok := Ok and (S.Exits = 1) and (S.ExitAt = Many);
        dAsk: Ok := Ok and (S.Replies = 10);
        dPump: Ok := Ok and (S.Replies = 1) and (S.Deepest = 2);
        dRaise: Ok := Ok and (S.Replies = 1) and (S.Raised = 9);
      else Ok := Ok and (S.Exits = 0);
      end;
      if (How = allPaint) and (Late >= 0) and not (Deed in [dStop, dClose]) then Ok := Ok and (Late > 0);
      if How = noTimer then Ok := Ok and (Late <= 0);
      Must(Ok, Format('%s, %s: %d messages, %d out of order, %d replies, %d exits, %d exceptions, %d elsewhere, %d by the timer',
        [Title[Deed], Under[How], S.Notes, S.Bad, S.Replies, S.Exits, S.Raised, S.Foreign, Late]));
    finally S.Free end;
  end;
  LspLateMs := Was;
end;

{ Alone }

procedure TestAlone;
var S: TSink; I, Free, Most: Integer; Before: Integer;
  // As the editor does, down to the last message in the queue.
  procedure Drive(Count: PInteger; Value: Integer);
  var T: QWord;
  begin
    T := GetTickCount64 + 5000;
    repeat Pump until (Count^ >= Value) or (GetTickCount64 > T);
  end;
begin
  S := TSink.Create;
  S.Quick := True;
  try
    for I := 1 to 200 do begin
      S.Replies := 0;
      S.Client.Request('t/sync', nil, S.Done);
      Drive(@S.Replies, 1);
    end;
    Must(S.Client.Load.Late = 0, Format('of 200 answers that come alone the timer delivers %d', [S.Client.Load.Late]));
    // Something could hold this process up for longer than a turn.
    Free := 0;
    Most := 0;
    for I := 1 to 20 do begin
      Before := S.Client.Load.Late;
      S.Notes := 0;
      S.Client.Notify('t/burst', TJSONObject.Create(['count', 40, 'text', Note]));
      S.Hold(40);
      Drive(@S.Notes, 40);
      Before := S.Client.Load.Late - Before;
      if Before = 0 then Inc(Free);
      if Before > Most then Most := Before;
    end;
    Must(Free >= 18, Format('%d of 20 small bursts need no timer, at most %d messages of one came by it', [Free, Most]));
    Keep(S.Bad = 0, 'all in order');
  finally S.Free end;
end;

{ Ending }

procedure TestEnding;
var S: TSink; P: THandle; T: QWord; Lane: TStuckLane; Hold: ILspSideLane; Seen, I: Integer; Polled: Boolean;
  procedure Kill;
  begin
    P := OpenProcess(PROCESS_TERMINATE or SYNCHRONIZE, False, S.Client.ProcessId);
    TerminateProcess(P, 3);
    WaitForSingleObject(P, 5000);
    CloseHandle(P);
  end;
begin
  OpenWindow;
  S := TSink.Create;
  try
    S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
    Keep(S.Hold(Many), 'a server crashes, and all it wrote waits');
    Kill;
    T := GetTickCount64 + LspStopLimit + 1000;
    Polled := True;
    while GetTickCount64 < T do begin
      Polled := S.Client.Poll and Polled;
      Sleep(50);
    end;
    Must((S.Exits = 0) and Polled, 'the client is polled for longer than its limit and drops none of it');
    S.How := allPaint;
    S.Loop(20000, @S.Exits, 1);
    S.Loop(50);
    Must((S.Notes = Many) and (S.Bad = 0) and (S.Exits = 1) and (S.ExitAt = Many), 'then all come, and the end once behind them');
    Keep(not S.Client.Poll and not S.Client.Running, 'and nothing keeps the dead connection');
  finally S.Free end;

  S := TSink.Create;
  Lane := TStuckLane.Create;
  Hold := Lane;
  try
    Lane.Gate := CreateEvent(nil, True, False, nil);
    S.Client.SideLane := Hold;
    S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
    S.Client.SideRequest('g', '{"pressure":{"total":1000}}');
    S.Hold(Many);
    T := GetTickCount64 + 5000;
    while not Lane.Inside and (GetTickCount64 < T) do Sleep(2);
    S.How := allPaint;
    InvalidateRect(Wnd, nil, False);
    S.Loop(20000, @S.Notes, 100);
    Seen := S.Notes;
    Keep((Seen < Many) and (S.Client.Load.Late > 0), 'the timer delivers, and the reader is stuck');
    S.Client.Stop(0);
    Keep(S.Client.ProcessId <> 0, 'Stop gives up and leaves both alive');
    I := S.Client.Load.InboxCount;
    S.Loop(300);
    Must((S.Notes = Seen) and (S.Client.Load.InboxCount = I), 'then no timer delivers any more');
    SetEvent(Lane.Gate);
    Sleep(300);
    S.Client.Stop(0);
    Keep(S.Client.ProcessId = 0, 'the next Stop cleans up');
  finally
    S.Free;
    CloseHandle(Lane.Gate);
    Hold := nil;
  end;
end;

{ Wake }

// An exception of the editor leaves the message loop of the LCL while the timer is
// due, and Windows does not report the timer again.
procedure TestWake;
var S: TSink; M: TMsg; T: QWord; How, Held, Posted: Integer; Was: Cardinal; Answer: DWORD; Waits: Boolean;
  // As the LCL: all that is there, but not what our own wake-ups post.
  procedure Empty;
  begin
    while PeekMessage(M, 0, 0, 0, PM_REMOVE) do if M.message <> WM_NULL then DispatchMessage(M);
  end;
begin
  OpenWindow;
  Was := LspLateMs;
  for How := 0 to 1 do begin
    S := TSink.Create;
    try
      S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
      S.Hold(Many);
      Sleep(30);
      Empty;
      InvalidateRect(Wnd, nil, False);
      CheckSynchronize;
      Sleep(60);
      Held := S.Notes;
      if How = 1 then PostMessage(Wnd, WM_USER, 0, 0);
      T := GetTickCount64 + 5000;
      while (GetTickCount64 < T) and (S.Notes < Many) do begin
        try Application.ProcessMessages except on EAbort do end;
        Sleep(5);
      end;
      Must((Held < Many) and (S.Notes = Many) and (S.Bad = 0), Format('%d exceptions of the editor while messages wait: %d before, %d after', [How, Held, S.Notes]));
    finally S.Free end;
  end;

  // Without a timer. Painting waits, and the message loop is about to sleep.
  S := TSink.Create;
  try
    S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
    S.Hold(Many);
    Sleep(30);
    LspLateMs := 0;
    Empty;
    InvalidateRect(Wnd, nil, False);
    CheckSynchronize;
    Answer := MsgWaitForMultipleObjects(0, nil, False, 1000, QS_ALLINPUT);
    Waits := GetQueueStatus(QS_PAINT) shr 16 <> 0;
    Must((S.Notes = Many) and Waits and (Answer <> WAIT_TIMEOUT), 'without a timer all come at once, and the message loop does not sleep while painting waits');
  finally
    LspLateMs := Was;
    S.Free;
  end;

  // A UI thread that is busy for long.
  S := TSink.Create;
  try
    S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
    S.Hold(Many);
    Sleep(30);
    Empty;
    InvalidateRect(Wnd, nil, False);
    CheckSynchronize;
    Held := S.Notes;
    Sleep(3000);
    Posted := 0;
    // The timer of Windows is one more.
    while PeekMessage(M, HWND(-1), WM_TIMER, WM_TIMER, PM_REMOVE) do begin
      Inc(Posted);
      if Posted > 200 then Break;
    end;
    Must((Held < Many) and (Posted > 0) and (Posted <= 6), Format('the wake-ups do not pile up, %d in 3 s', [Posted]));
    S.Loop(5000, @S.Notes, Many);
    Keep((S.Notes = Many) and (S.Bad = 0), 'and losing them loses no message');
  finally S.Free end;
end;

{ Crash }

// More than the inbox takes, and callbacks that take longer than the client waits.
procedure TestCrash;
var S: TSink; P: THandle; Next: QWord; T: QWord; On_: Boolean; Left: Integer;
begin
  OpenWindow;
  S := TSink.Create(dSlow);
  try
    S.How := allPaint;
    S.Client.Notify('t/burst', TJSONObject.Create(['count', 6000, 'text', Note]));
    Keep(S.Hold(LspInboxCount), 'the inbox is full and the reader waits');
    P := OpenProcess(PROCESS_TERMINATE or SYNCHRONIZE, False, S.Client.ProcessId);
    TerminateProcess(P, 3);
    WaitForSingleObject(P, 5000);
    CloseHandle(P);
    T := GetTickCount64 + 100000;
    Next := 0;
    On_ := True;
    while (S.Exits = 0) and (GetTickCount64 < T) do begin
      if On_ and (GetTickCount64 >= Next) then begin
        On_ := S.Client.Poll;
        Next := GetTickCount64 + LspPollMs;
      end;
      S.Loop(5);
    end;
    Left := S.Client.Load.InboxCount;
    S.Loop(100);
    Must((S.Exits = 1) and (Left = 0) and (S.ExitAt >= LspInboxCount) and (S.Notes = S.ExitAt),
      Format('a crashed server: %d messages, then the end, %d dropped', [S.ExitAt, Left]));
    Keep(S.Bad = 0, 'all in order');
    Keep(not S.Client.Poll and not S.Client.Running, 'and nothing keeps the dead connection');
  finally S.Free end;
end;

{ Spoiled }

var
  Whole: TMemoryManager;
  Poor: DWORD; // the thread that gets no memory once

procedure Allow;
begin
  if (Poor = 0) or (GetCurrentThreadId <> Poor) then Exit;
  Poor := 0;
  raise EOutOfMemory.Create('no memory, on purpose');
end;

function LackGet(Size: PtrUInt): Pointer; begin Allow; Result := Whole.GetMem(Size) end;
function LackAll(Size: PtrUInt): Pointer; begin Allow; Result := Whole.AllocMem(Size) end;
function LackMore(var P: Pointer; Size: PtrUInt): Pointer; begin if Size > 0 then Allow; Result := Whole.ReAllocMem(P, Size) end;

type
  TPoorLane = class(TPlainLane, ILspSideLane)
    Taken: Integer;
    function Accept(Id, Size: Integer): Boolean;
    procedure Receive(Id: Integer; const Text: ILspText);
  end;

// From here to Receive the reader gets no memory.
function TPoorLane.Accept(Id, Size: Integer): Boolean;
begin
  Poor := GetCurrentThreadId;
  Result := True;
end;

procedure TPoorLane.Receive(Id: Integer; const Text: ILspText);
begin
  Poor := 0;
  if (Text <> nil) and (Text.Size = 0) then Inc(Taken);
end;

procedure TestSpoiled;
var W: TWire; Lane: TPoorLane; Hold: ILspSideLane; Lack: TMemoryManager; Id: Integer;
  function Ended: Boolean; begin Result := (Lane.Taken > 0) or (W.Exits > 0) end;
begin
  GetMemoryManager(Whole);
  Lack := Whole;
  Lack.GetMem := LackGet;
  Lack.AllocMem := LackAll;
  Lack.ReAllocMem := LackMore;
  SetMemoryManager(Lack);
  W := TWire.Create;
  Lane := TPoorLane.Create;
  Hold := Lane;
  try
    W.Client.SideLane := Hold;
    Id := W.Client.SideRequest('t/mute', '{}');
    // An ID that only the parser takes for one of the graph's.
    W.Tell('t/raw', TJSONObject.Create(['text', Framed(Format('{"id":%d.0,"result":[]}', [Id]))]).AsJSON);
    Await(Ended, 5000);
    Must((Lane.Taken = 1) and (W.Exits = 0), 'a spoiled reply for the graph takes no memory');
    Keep(W.Works and (W.Client.SideOwed = 0), 'and the connection goes on');
  finally
    W.Free;
    Hold := nil;
    SetMemoryManager(Whole);
  end;
end;

{ Freed }

var
  Watched: Pointer; // the tree of the message whose callback raises
  WatchedGone: Boolean;

function SpyFree(P: Pointer): PtrUInt;
begin
  if (P <> nil) and (P = Watched) then begin
    Watched := nil;
    WatchedGone := True;
  end;
  Result := Whole.FreeMem(P);
end;

function SpyFreeSize(P: Pointer; Size: PtrUInt): PtrUInt;
begin
  if (P <> nil) and (P = Watched) then begin
    Watched := nil;
    WatchedGone := True;
  end;
  Result := Whole.FreeMemSize(P, Size);
end;

type
  TFreedSink = class(TSink)
    Handled, Kept: Integer;
    procedure Fails(const Method: String; Params: TJSONValue);
    procedure Handle(Sender: TObject; E: Exception);
    procedure Run;
  end;

procedure TFreedSink.Fails(const Method: String; Params: TJSONValue);
begin
  Inc(Notes);
  if not Quick then Burn;
  if How = allPaint then InvalidateRect(Wnd, nil, False);
  if Notes mod 100 <> 0 then Exit;
  WatchedGone := False;
  Watched := Pointer(Params);
  raise Exception.Create('late');
end;

// The application's handler can open a dialog, and a large tree would stay as long.
procedure TFreedSink.Handle(Sender: TObject; E: Exception);
begin
  Inc(Handled);
  if not WatchedGone then Inc(Kept);
  WatchedGone := False;
end;

procedure TFreedSink.Run;
var M: TMsg; T: QWord;
begin
  T := GetTickCount64 + 20000;
  while (GetTickCount64 < T) and (Replies = 0) do
    try
      CheckSynchronize;
      if PeekMessage(M, 0, 0, 0, PM_REMOVE) then DispatchMessage(M) else MsgWaitForMultipleObjects(0, nil, False, 10, QS_ALLINPUT);
    except on E: Exception do Handle(nil, E) end;
end;

procedure TestFreed;
const Path: array[0..3] of String = ('the queue', 'the timer', 'the queue without a timer', 'the wake-up behind the timer');
var S: TFreedSink; I, Late: Integer; Was: Cardinal; Spy: TMemoryManager; Right: Boolean;
begin
  OpenWindow;
  Was := LspLateMs;
  GetMemoryManager(Whole);
  Spy := Whole;
  Spy.FreeMem := SpyFree;
  Spy.FreeMemSize := SpyFreeSize;
  SetMemoryManager(Spy);
  try
    for I := 0 to High(Path) do begin
      S := TFreedSink.Create;
      try
        S.Client.OnNotification := S.Fails;
        Application.OnException := S.Handle;
        S.Quick := I = 0; // all in one turn
        if I in [1, 2] then S.How := allPaint;
        if I = 2 then LspLateMs := 0;
        S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', '{"method":"n#","params":[1,[2,3],"four"]}']));
        S.Client.Request('t/sync', nil, S.Done);
        S.Hold(Many + 1);
        Always := I = 3;
        if I > 0 then InvalidateRect(Wnd, nil, False);
        S.Run;
        Always := False;
        LspLateMs := Was;
        Late := S.Client.Load.Late;
        // Nothing else paints or types here, so the queue delivers all in the first case.
        if I in [1, 3] then Right := Late > 100 else Right := Late < 100;
        Keep((S.Notes = Many) and (S.Handled = 9) and Right, Format('%s: %d exceptions, %d messages by the timer', [Path[I], S.Handled, Late]));
        Keep(S.Kept = 0, Format('the message is freed before the exception is handled, %d times it was not', [S.Kept]));
      finally
        Always := False;
        LspLateMs := Was;
        S.Free;
      end;
    end;
  finally SetMemoryManager(Whole) end;
end;

{ Quick }

// Servers that never stop, and callbacks that take less time than the way to them.
procedure TestQuick;
const Life = 3000;
var S: TSink; I, Calls, Before, Most: Integer; T: QWord;
begin
  OpenWindow;
  S := TSink.Create;
  try
    S.Quick := True;
    for I := 1 to 3 do S.Client.Notify('t/spawn', TJSONObject.Create(['ms', Life, 'chatty', True]));
    Calls := 0;
    Most := 0;
    T := GetTickCount64;
    repeat
      Before := S.Notes;
      TransportKit.Pump;
      Inc(Calls);
      if S.Notes - Before > Most then Most := S.Notes - Before;
    until GetTickCount64 - T >= Life div 2;
    Must((S.Notes > 5000) and (Most < S.Notes div 4) and (GetTickCount64 - T < Life), Format('a call of the message loop ends while messages never do: %d calls, %d messages, %d in one at most',
      [Calls, S.Notes, Most]));
  finally S.Free end;
end;

{ Return }

type
  // Ends what the message loop is in. The time tells whether that happened.
  TEnder = class
    Form: TForm;
    Asked: QWord;
    procedure Close(Sender: TObject);
    procedure Leave(Sender: TObject);
  end;

procedure TEnder.Close(Sender: TObject);
begin
  if Asked = 0 then Asked := GetTickCount64;
  Form.ModalResult := mrOk;
end;

procedure TEnder.Leave(Sender: TObject);
begin
  if Asked = 0 then Asked := GetTickCount64;
  Application.Terminate;
end;

// Servers that never stop, and each message makes the window need painting, which takes
// longer than a break. The message loop must come to its end all the same.
procedure TestReturn;
const
  Life = 5000; Limit = 2000;
  Slow: array[0..3] of Integer = (0, 5, 15, 60);
  Title: array[0..2] of String = ('ProcessMessages returns', 'a modal window closes', 'the program ends when it is told to');
var S: TSink; Kind, I, K: Integer; T, Took, First, Longest: QWord; Timer: TTimer; E: TEnder; Count: Integer;

  procedure Start;
  var K: Integer;
  begin
    S := TSink.Create;
    S.How := allPaint;
    for K := 1 to 3 do S.Client.Notify('t/spawn', TJSONObject.Create(['ms', Life, 'chatty', True]));
    S.Loop(5000, @S.Notes, 200);
  end;

  procedure Finish;
  begin
    PaintMs := 0;
    FreeAndNil(S);
  end;

begin
  OpenWindow;
  Application.Initialize;
  E := TEnder.Create;
  Timer := TTimer.Create(nil);
  Timer.Enabled := False;
  Timer.Interval := 200;
  try
    for Kind := 0 to 2 do
      for I := 0 to High(Slow) do begin
        if (Kind = 2) and (I <> 2) then Continue; // Terminate cannot be taken back
        PaintMs := Slow[I];
        Start;
        E.Asked := 0;
        Count := S.Notes;
        T := GetTickCount64;
        First := 0;
        Longest := 0;
        case Kind of
          0: begin
            repeat
              First := GetTickCount64;
              Application.ProcessMessages;
              First := GetTickCount64 - First;
              if First > Longest then Longest := First;
            until GetTickCount64 - T >= 600;
          end;
          1: begin
            E.Form := TForm.CreateNew(nil);
            E.Form.SetBounds(0, 0, 50, 50);
            Timer.OnTimer := E.Close;
            Timer.Enabled := True;
            E.Form.ShowModal;
            Timer.Enabled := False;
            First := E.Asked;
            FreeAndNil(E.Form);
          end;
          2: begin
            Timer.OnTimer := E.Leave;
            Timer.Enabled := True;
            Application.Run;
            Timer.Enabled := False;
            First := E.Asked;
          end;
        end;
        Took := GetTickCount64 - T;
        if Kind = 0 then Must((Longest < Limit) and (S.Notes > Count), Format('%s while messages never end and painting takes %d ms: after %d ms at most, %d messages',
          [Title[Kind], Slow[I], Longest, S.Notes - Count]))
        else Must((First > 0) and (Took < Limit) and (S.Notes > Count), Format('%s while messages never end and painting takes %d ms: after %d ms, a timer after %d, %d messages',
          [Title[Kind], Slow[I], Took, First - T, S.Notes - Count]));
        Finish;
        if (Kind < 1) or (I < High(Slow)) then Continue;

        // Painting that goes on by itself, longer than the time between two rests. The
        // message loop cannot end then, but the messages must come.
        S := TSink.Create;
        S.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
        S.Hold(Many);
        PaintMs := 120;
        Always := True;
        InvalidateRect(Wnd, nil, False);
        S.Loop(10000, @S.Notes, Many);
        Always := False;
        Must(S.Notes = Many, Format('all messages come while painting of 120 ms never ends, %d of %d', [S.Notes, Many]));
        Finish;

        // Only the timer of Windows, no thread that wakes. Nothing needs painting.
        LspWakeOff := True;
        S := TSink.Create;
        for K := 1 to 3 do S.Client.Notify('t/spawn', TJSONObject.Create(['ms', Life, 'chatty', True]));
        S.Loop(5000, @S.Notes, 200);
        Longest := 0;
        T := GetTickCount64;
        repeat
          First := GetTickCount64;
          Application.ProcessMessages;
          First := GetTickCount64 - First;
          if First > Longest then Longest := First;
        until GetTickCount64 - T >= 600;
        Must((Longest < Limit) and (S.Client.Load.Late > 0), Format('ProcessMessages returns without the thread as well: after %d ms at most, %d messages by the timer', [Longest, S.Client.Load.Late]));
        LspWakeOff := False;
        Finish;
      end;
  finally
    Always := False;
    LspWakeOff := False;
    Timer.Free;
    E.Free;
  end;
end;

{ Again }

// A client ends during a rest, while something waits. For the next client that does not
// count as a rest that was of no use, after which the next one comes only after 1 s.
procedure TestAgain;
var A, B: TSink; M: TMsg; T: QWord; Before: Integer;
begin
  OpenWindow;
  Application.Initialize;
  A := TSink.Create;
  B := TSink.Create;
  try
    A.Client.Notify('t/burst', TJSONObject.Create(['count', Many, 'text', Note]));
    A.Hold(Many);
    Sleep(1100); // now a rest is due in any case
    while PeekMessage(M, 0, 0, 0, PM_REMOVE) do if M.message <> WM_NULL then DispatchMessage(M);
    InvalidateRect(Wnd, nil, False);
    CheckSynchronize;
    Before := A.Notes;
    Sleep(20);
    // The break ends, and painting waits: a rest begins instead of a turn.
    while PeekMessage(M, 0, WM_TIMER, WM_TIMER, PM_REMOVE) do DispatchMessage(M);
    Keep((Before > 0) and (Before < Many) and (A.Notes = Before), Format('a client ends during a rest, after %d messages', [Before]));
    A.Drop;
    T := GetTickCount64;
    B.How := allPaint;
    PaintMs := 60;
    B.Client.Notify('t/burst', TJSONObject.Create(['count', 5000, 'text', Note]));
    B.Loop(5000, @B.Notes, 50);
    Application.ProcessMessages;
    T := GetTickCount64 - T;
    Must((T < 600) and (B.Notes >= 50) and (B.Notes < 5000), Format('ProcessMessages returns %d ms after that, during the messages of the next client, %d of 5000', [T, B.Notes]));
  finally
    PaintMs := 0;
    A.Free;
    B.Free;
  end;
end;

{ Rests }

type
  TEnds = class
    Ended, Calls: Integer;
    Outcome: TLspOutcome;
    procedure Finished(Sender: TObject; Id: Integer; O: TLspOutcome);
    procedure Places(const List: TLspLocations; const Error: String);
  end;

procedure TEnds.Finished(Sender: TObject; Id: Integer; O: TLspOutcome); begin Inc(Ended); Outcome := O end;
procedure TEnds.Places(const List: TLspLocations; const Error: String); begin Inc(Calls) end;

procedure TestRests;
const Rounds = 10; Part = 500;
var H: THost; S: TPeerSession; E: TEnds; I, Id: Integer;
  function Over: Boolean; begin Result := E.Ended > 0 end;
begin
  LspStallNotice := 500;
  LspStallLimit := 2000;
  H := THost.Create;
  E := TEnds.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    S.OnFinished := E.Finished;
    H.Settle;
    for I := 1 to Rounds do begin
      S.Tell('t/busy', Format('{"ms":%d,"how":"burn"}', [Part + 200]));
      S.Tell('t/deaf', Format('{"ms":%d}', [Part]));
    end;
    S.FindDefinitions(Files + 'a.cpp', 1, 1, False, E.Places, @Id);
    Await(Over, 30000);
    Must((E.Ended = 1) and (E.Outcome = loSuccess) and (E.Calls = 1),
      Format('a server that rests %d times for %d ms and works in between is waited for, the limit is %d', [Rounds, Part, LspStallLimit]));
    Await(Over, 100);
    E.Ended := 0;
    // The place that gets no answer.
    if S.FindDefinitions(Files + 'a.cpp', 98, 1, False, E.Places, @Id) then Await(Over, 8000);
    Keep((E.Ended = 1) and (E.Outcome = loError), 'one that only rests is not');
  finally
    H.Free;
    E.Free;
  end;
end;

{ Version }

type
  TFaults = class
    Count: Integer;
    procedure Failed(Sender: TObject; E: Exception);
  end;

procedure TFaults.Failed(Sender: TObject; E: Exception); begin Inc(Count) end;

procedure TestVersion;
const Odd: array[0..7] of String = ('1e300', '-1e300', '99999999999999999999', '9223372036854775807', '-9223372036854775808', '1.5', '"1"', '2');
var H: THost; S: TPeerSession; F: TFaults; V: String; T: QWord; Refused: Integer;
  procedure Send(const Version, Text: String);
  begin
    S.Tell('t/raw', TJSONObject.Create(['text', Framed('{"method":"textDocument/publishDiagnostics","params":{"uri":"' + PathToUri(Files + 'a.cpp') +
      '","version":' + Version + ',"diagnostics":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},"message":"' + Text + '"}]}}')]).AsJSON);
  end;
  function Shown: String;
  begin
    Result := '';
    if Length(S.Diagnostics(Files + 'a.cpp')) > 0 then Result := S.Diagnostics(Files + 'a.cpp')[0].Message;
  end;
  procedure Turn(const Until_: String);
  begin
    T := GetTickCount64 + 5000;
    repeat
      try TransportKit.Pump except on E: Exception do F.Failed(nil, E) end;
    until (Shown = Until_) or (GetTickCount64 >= T);
  end;
begin
  F := TFaults.Create;
  Application.OnException := F.Failed;
  H := THost.Create;
  try
    S := H.Open('a.cpp', 'int a;');
    H.Settle;
    Refused := 0;
    for V in Odd do begin
      Send('1', 'before ' + V);
      Turn('before ' + V);
      Send(V, 'odd');
      Send('null', 'after');
      Turn('after');
      if Shown = 'after' then Inc(Refused);
    end;
    Must(F.Count = 0, Format('none of %d odd versions raises, %d exceptions', [Length(Odd), F.Count]));
    Keep(Refused = Length(Odd), 'what comes behind them is shown');
    Send('1', 'right');
    Turn('right');
    for V in Odd do Send(V, 'wrong');
    // The answer to this comes behind them.
    S.Text('a.cpp');
    Keep(Shown = 'right', 'and theirs are not');
  finally
    H.Free;
    Application.OnException := nil;
    F.Free;
  end;
end;

end.
