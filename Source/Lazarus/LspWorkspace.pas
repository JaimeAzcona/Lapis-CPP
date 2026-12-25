// SPDX-License-Identifier: GPL-2.0-or-later
unit LspWorkspace;

{$mode delphi}{$H+}

interface

uses SysUtils, fpjson, FpcJsonAccess, LspClient;

type
  // Return a new JSON value (owned by the caller) or nil for unknown settings.
  TLspSettingReader = function(const Section, ScopeUri: String): TJSONData of object;

  // A session describes the same root at initialization and on later queries.
  TLspWorkspace = class
  private
    FRoot: String;
    function Folders: TJSONData;
  public
    OnSetting: TLspSettingReader;
    // Tell the server that it may report the progress of its own work.
    Progress: Boolean;
    constructor Create(const Root: String);
    function InitializeParams: TJSONObject;
    function Request(const Method: String; Params: TJSONData; out ErrorCode: Integer): TJSONData;
    property Root: String read FRoot;
  end;

implementation

uses Windows;

constructor TLspWorkspace.Create(const Root: String);
begin
  inherited Create;
  if Root <> '' then begin
    FRoot := ExpandFileName(Root);
    if Length(FRoot) > 3 then FRoot := ExcludeTrailingPathDelimiter(FRoot);
  end;
end;

function TLspWorkspace.Folders: TJSONData;
var Name: String;
begin
  if FRoot = '' then Exit(TJSONNull.Create);
  Name := ExtractFileName(FRoot);
  if Name = '' then Name := FRoot;
  Result := TJSONArray.Create([TJSONObject.Create(['uri',PathToUri(FRoot),'name',Name])]);
end;

function TLspWorkspace.InitializeParams: TJSONObject;
var TextDoc, Caps: TJSONObject;
begin
  TextDoc := TJSONObject.Create;
  TextDoc.Add('synchronization', TJSONObject.Create(['didSave',True]));
  TextDoc.Add('publishDiagnostics', TJSONObject.Create(['versionSupport',True]));
  TextDoc.Add('completion', TJSONObject.Create(['completionItem',
    TJSONObject.Create(['snippetSupport',False])]));
  TextDoc.Add('hover', TJSONObject.Create(['contentFormat',TJSONArray.Create(['plaintext'])]));
  TextDoc.Add('signatureHelp', TJSONObject.Create);
  TextDoc.Add('references', TJSONObject.Create);
  TextDoc.Add('rename', TJSONObject.Create);
  // CodeAction literals, so quick fixes arrive as edits and not as server commands.
  TextDoc.Add('codeAction', TJSONObject.Create(['codeActionLiteralSupport', TJSONObject.Create(['codeActionKind',
    TJSONObject.Create(['valueSet', TJSONArray.Create(['quickfix', 'refactor', 'source'])])])]));
  Caps := TJSONObject.Create(['textDocument',TextDoc,'workspace',
    TJSONObject.Create(['workspaceFolders',True,'configuration',True]),
    'general',TJSONObject.Create(['positionEncodings',TJSONArray.Create(['utf-16','utf-8','utf-32'])])]);
  if Progress then Caps.Add('window', TJSONObject.Create(['workDoneProgress',True]));
  Result := TJSONObject.Create(['processId',Integer(GetCurrentProcessId),
    'clientInfo',TJSONObject.Create(['name','Lapis++']), 'capabilities',Caps,
    'workspaceFolders',Folders]);
  if FRoot = '' then Result.Add('rootUri', TJSONNull.Create)
  else Result.Add('rootUri', PathToUri(FRoot));
end;

function TLspWorkspace.Request(const Method: String; Params: TJSONData; out ErrorCode: Integer): TJSONData;
var Items, Values: TJSONArray; Item, Value: TJSONData; I: Integer;
begin
  ErrorCode := 0;
  if Method = 'workspace/workspaceFolders' then Exit(Folders);
  if Progress and (Method = 'window/workDoneProgress/create') then Exit(TJSONNull.Create);
  Result := nil;
  if Method <> 'workspace/configuration' then begin
    ErrorCode := -32601;
    Exit;
  end;
  ErrorCode := -32602;
  if not (Params is TJSONObject) or not (Params.TryGetValue<TJSONArray>('items', Items)) then Exit;
  Values := TJSONArray.Create;
  try
    for I := 0 to Items.Count - 1 do begin
      Item := Items.Items[I];
      if not (Item is TJSONObject) then Exit;
      Value := nil;
      if Assigned(OnSetting) then
        Value := OnSetting(Item.GetValue<String>('section',''), Item.GetValue<String>('scopeUri',''));
      if not Assigned(Value) then Value := TJSONNull.Create;
      Values.Add(Value);
    end;
    ErrorCode := 0;
    Result := Values;
    Values := nil;
  finally Values.Free end;
end;

end.
