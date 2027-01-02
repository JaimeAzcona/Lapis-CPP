// SPDX-License-Identifier: GPL-2.0-or-later
program PassivePolicyTests;
{$mode delphi}{$H+}
uses Interfaces, SysUtils, SpiderBroker;
var Checks: Integer;
procedure Check(Ok: Boolean; const Description: String);
begin
  if not Ok then raise Exception.Create(Description);
  Inc(Checks);
end;
procedure TestServer(const Server: String);
const Path = 'C:\project\main.cpp';
begin
  Check(PassiveDecision(Server, 'textDocument/documentSymbol', Path, '{}', 1024) = pdEligible, 'outline');
  Check(PassiveDecision(Server, 'textDocument/prepareCallHierarchy', Path, '{}', 1024) = pdEligible, 'prepare');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, '{}', 1024) = pdEligible, 'definition');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, '{}', 0, True) = pdUnsent, 'unsent text');
  Check(PassiveDecision(Server, 'textDocument/references', Path, '{}', 0, True) = pdExplicitOnly, 'unsent and not allowed');
  Check(PassiveDecision(Server, 'callHierarchy/incomingCalls', Path, '{}', 1024) = pdExplicitOnly, 'incoming');
  Check(PassiveDecision(Server, 'callHierarchy/outgoingCalls', Path, '{}', 1024) = pdExplicitOnly, 'outgoing');
  Check(PassiveDecision(Server, 'textDocument/references', Path, '{}', 1024) = pdExplicitOnly, 'references');
  Check(PassiveDecision(Server, 'textDocument/definition', '', '{}', 1024) = pdWorkload, 'empty path');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, StringOfChar('x', 4097), 1024) = pdWorkload, 'large request');
  Check(PassiveDecision(Server, 'textDocument/definition', StringOfChar('x', 1025), '{}', 1024) = pdWorkload, 'long path');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, '{}', 0) = pdWorkload, 'unknown size');
end;
begin
  TestServer('clangd');
  TestServer('Pyright');
  Check(PassiveDecision('clangd', 'textDocument/definition', 'a', '{}', 262145) = pdWorkload, 'large C++');
  Check(PassiveDecision('Pyright', 'textDocument/definition', 'a', '{}', 65537) = pdWorkload, 'large Python');
  Check(PassiveDecision('Pyright', 'textDocument/typeDefinition', 'a', '{}', 1024) = pdWorkload, 'Python type definition');
  Check(PassiveDecision('clangd', 'textDocument/prepareTypeHierarchy', 'a', '{}', 1024) = pdEligible, 'C++ class');
  Check(PassiveDecision('clangd', 'typeHierarchy/supertypes', 'a', '{}', 1024) = pdEligible, 'direct bases');
  Check(PassiveDecision('clangd', 'typeHierarchy/supertypes', 'a', StringOfChar('x', 4097), 1024) = pdWorkload, 'a class with a large hierarchy');
  Check(PassiveDecision('clangd', 'typeHierarchy/subtypes', 'a', '{}', 1024) = pdExplicitOnly, 'derived classes');
  Check(PassiveDecision('Pyright', 'typeHierarchy/supertypes', 'a', '{}', 1024) <> pdEligible, 'no Python classes');
  Check(PassiveDecision('unknown', 'textDocument/definition', 'a', '{}', 1024) = pdUnknownServer, 'unknown server');
  Check(PassiveDecision('clangd', 'workspace/symbol', 'a', '{}', 1024) = pdExplicitOnly, 'unknown method');
  WriteLn('Passive policy checks: ', Checks);
end.
