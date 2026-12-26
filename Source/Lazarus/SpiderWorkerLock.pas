// SPDX-License-Identifier: GPL-2.0-or-later
unit SpiderWorkerLock;

{$mode delphi}{$H+}

interface

uses Windows;

// Only the worker uses these wrappers. The UI retains ordinary critical-section
// ownership. Save the native priority so nested acquisitions restore correctly.
function EnterSpiderWorkerLock(var Lock: TRTLCriticalSection): LongInt;
procedure LeaveSpiderWorkerLock(var Lock: TRTLCriticalSection; Previous: LongInt);

implementation

function EnterSpiderWorkerLock(var Lock: TRTLCriticalSection): LongInt;
var Priority: LongInt;
begin
  Result := THREAD_PRIORITY_NORMAL;
  Priority := GetThreadPriority(GetCurrentThread);
  // Elevate before acquisition so a below-normal worker cannot own the UI lock.
  // Windows may refuse a priority change. Keep the existing lock behavior and
  // report the loss of the mitigation to the debugger in that case.
  if Priority = $7FFFFFFF then
    OutputDebugString('SpiderWorker: cannot read thread priority')
  else if Priority < THREAD_PRIORITY_NORMAL then begin
    if SetThreadPriority(GetCurrentThread, THREAD_PRIORITY_NORMAL) then
      Result := Priority
    else
      OutputDebugString('SpiderWorker: cannot elevate thread priority');
  end;
  EnterCriticalSection(Lock);
end;

procedure LeaveSpiderWorkerLock(var Lock: TRTLCriticalSection; Previous: LongInt);
begin
  LeaveCriticalSection(Lock);
  if (Previous <> THREAD_PRIORITY_NORMAL) and not SetThreadPriority(GetCurrentThread, Previous) then
    OutputDebugString('SpiderWorker: cannot restore thread priority');
end;

end.
