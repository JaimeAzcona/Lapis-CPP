// SPDX-License-Identifier: GPL-2.0-or-later
unit LspCapabilities;

{$mode delphi}{$H+}

interface

uses fpjson;

type
  TLspFeature = (lfDefinition, lfDeclaration, lfCompletion, lfSignatureHelp,
    lfReferences, lfRename, lfHover, lfDocumentSymbol, lfWorkspaceSymbol, lfCodeAction,
    lfCallHierarchy, lfHighlight, lfSyntaxTree, lfDocumentLink, lfTypeHierarchy);
  TLspFeatures = set of TLspFeature;

// Snapshot the static providers in an initialize result. The JSON is borrowed
// for this call only. The client does not advertise dynamic registration.
function ReadLspFeatures(InitializeResult: TJSONData): TLspFeatures;

implementation

function ReadLspFeatures(InitializeResult: TJSONData): TLspFeatures;
const
  Providers: array[TLspFeature] of String = ('definitionProvider', 'declarationProvider',
    'completionProvider', 'signatureHelpProvider', 'referencesProvider', 'renameProvider', 'hoverProvider',
    'documentSymbolProvider', 'workspaceSymbolProvider', 'codeActionProvider',
    'callHierarchyProvider', 'documentHighlightProvider', 'astProvider', 'documentLinkProvider',
    'typeHierarchyProvider');
var
  Capabilities, Provider: TJSONData;
  Feature: TLspFeature;
begin
  Result := [];
  if not (InitializeResult is TJSONObject) then Exit;
  Capabilities := TJSONObject(InitializeResult).Find('capabilities');
  if not (Capabilities is TJSONObject) then Exit;
  for Feature := Low(TLspFeature) to High(TLspFeature) do begin
    Provider := TJSONObject(Capabilities).Find(Providers[Feature]);
    // Completion and signature help use options objects. Other providers
    // also allow true in place of options.
    if (Provider is TJSONObject) or
       (not (Feature in [lfCompletion, lfSignatureHelp]) and
        (Provider is TJSONBoolean) and Provider.AsBoolean) then
      Include(Result, Feature);
  end;
end;

end.
