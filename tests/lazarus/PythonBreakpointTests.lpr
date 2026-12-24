// SPDX-License-Identifier: GPL-2.0-or-later
program PythonBreakpointTests;
{$mode delphi}{$H+}
uses Interfaces, Classes, SysUtils, fpjson, PythonDebugModel;

var
  Points, Saved: TPythonPoints;
  Queue: TStringList;
  Root, Path, Other: String;
  Checks: Integer;
  Changed: TJSONObject;

procedure Check(OK: Boolean; const Caption: String);
begin
  if not OK then raise Exception.Create('FAIL: '+Caption);
  Inc(Checks);
  WriteLn('PASS: ',Caption);
end;

procedure Send(const Tag, Source: String; Count: Integer);
var Pending: TPendingBreakpoints; Args: TJSONObject;
begin
  Pending := TPendingBreakpoints.Create;
  Queue.AddObject(Tag,Pending);
  Args := Points.Request(Source,Pending);
  try Check(Args.Arrays['breakpoints'].Count=Count,Tag+' sends only desired lines')
  finally Args.Free end;
end;

procedure Reply(const Tag: String; Success: Boolean; Id: Integer=-1; Apply: Boolean=True);
var Response: TJSONObject; Values: TJSONArray; Source: String; N: Integer;
begin
  Values := TJSONArray.Create;
  Response := TJSONObject.Create(['success',Success,'body',TJSONObject.Create(['breakpoints',Values])]);
  try
    if Id>=0 then Values.Add(TJSONObject.Create(['verified',True,'line',3,'id',Id]));
    Check(Points.ResolveRequest(Queue,Tag,Response,Source,N)=Apply,Tag+' response order');
  finally Response.Free end;
end;

begin
  Root := ExpandFileName(ParamStr(1));
  if (ParamCount<>1) or DirectoryExists(Root) or not ForceDirectories(Root) then
    raise Exception.Create('Expected a new scratch directory');
  Path := Root+'\sample.py'; Other := Root+'\other.py';
  TFileStream.Create(Path,fmCreate).Free;
  Queue := TStringList.Create;
  Queue.OwnsObjects := True;
  Points := TPythonPoints.Create(Root,Root);
  Changed := TJSONObject.Create(['id',0,'verified',True,'line',5]);
  try
    Points.Toggle(Path,2); Send('install',Path,1); Reply('install',True,0);
    Check(Assigned(Points.Find(Path,3)),'acknowledged relocation');
    Points.Toggle(Path,3); Send('remove',Path,0); Reply('remove',False);
    Check(Assigned(Points.Find(Path,3)) and (Points.Find(Path,3).AdapterId=0),
      'rejected removal retains the active marker');
    Check(Points.ChangeVerification(Path,Changed) and Assigned(Points.Find(Path,5)),
      'event relocates retained marker');
    Points.Edit(Path,1,1,1);
    Check(Assigned(Points.Find(Path,6)),'retained marker follows edits');
    Points.ReloadFile(Path);
    Check(Assigned(Points.Find(Path,5)),'retained marker follows reload');
    Saved := TPythonPoints.Create(Root,Root);
    try Check(not Assigned(Saved.Find(Path,2)),'removal stays saved')
    finally Saved.Free end;
    Points.Toggle(Path,5); Send('retry',Path,0); Reply('retry',True);
    Check(not Assigned(Points.Find(Path,5)) and not Points.ChangeVerification(Path,Changed),
      'retry retires marker and adapter ID');

    Points.Toggle(Path,2); Send('late add',Path,1);
    Points.Toggle(Path,2); Send('early rejection',Path,0);
    Reply('early rejection',False); Reply('late add',True,7);
    Check(Assigned(Points.Find(Path,3)) and (Points.Find(Path,3).AdapterId=7),
      'rejection before original acceptance preserves active marker');
    Send('clear again',Path,0); Reply('clear again',True);

    Points.Toggle(Path,2); Send('obsolete add',Path,1);
    Points.Toggle(Other,2); Send('other file',Other,1);
    Points.Toggle(Path,2); Send('accepted clear',Path,0);
    Reply('accepted clear',True); Reply('obsolete add',True,8,False);
    Reply('other file',True,9);
    Check(not Assigned(Points.Find(Path,3)) and Assigned(Points.Find(Other,3)),
      'newer acceptance supersedes only the matching file');
    Points.Toggle(Other,3); Send('failed clear',Other,0); Reply('failed clear',False);
    Points.ClearVerification;
    Check(not Assigned(Points.Find(Other,3)) and (Queue.Count=0),'session teardown');
    WriteLn(Checks,' Python breakpoint checks passed');
  finally Changed.Free; Points.Free; Queue.Free end;
end.
