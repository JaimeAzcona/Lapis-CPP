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
  Check(PassiveDecision(Server, 'textDocument/documentSymbol', Path, '{}', 1024, 0) = pdEligible, 'outline');
  Check(PassiveDecision(Server, 'textDocument/prepareCallHierarchy', Path, '{}', 1024, 0) = pdEligible, 'prepare');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, '{}', 1024, 40) = pdEligible, 'bounded cost');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, '{}', 1024, 41) = pdSlow, 'slow');
  Check(PassiveDecision(Server, 'callHierarchy/incomingCalls', Path, '{}', 1024, 0) = pdDeepOnly, 'incoming');
  Check(PassiveDecision(Server, 'callHierarchy/outgoingCalls', Path, '{}', 1024, 0) = pdDeepOnly, 'outgoing');
  Check(PassiveDecision(Server, 'textDocument/references', Path, '{}', 1024, 0) = pdDeepOnly, 'references');
  Check(PassiveDecision(Server, 'textDocument/definition', '', '{}', 1024, 0) = pdWorkload, 'empty path');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, StringOfChar('x', 4097), 1024, 0) = pdWorkload, 'large request');
  Check(PassiveDecision(Server, 'textDocument/definition', StringOfChar('x', 1025), '{}', 1024, 0) = pdWorkload, 'long path');
  Check(PassiveDecision(Server, 'textDocument/definition', Path, '{}', 0, 0) = pdWorkload, 'unknown size');
end;
begin
  TestServer('clangd');
  TestServer('Pyright');
  Check(PassiveDecision('clangd', 'textDocument/definition', 'a', '{}', 262145, 0) = pdWorkload, 'large C++');
  Check(PassiveDecision('Pyright', 'textDocument/definition', 'a', '{}', 65537, 0) = pdWorkload, 'large Python');
  Check(PassiveDecision('Pyright', 'textDocument/typeDefinition', 'a', '{}', 1024, 0) = pdWorkload, 'Python type definition');
  Check(PassiveDecision('unknown', 'textDocument/definition', 'a', '{}', 1024, 0) = pdUnknownServer, 'unknown server');
  Check(PassiveDecision('clangd', 'workspace/symbol', 'a', '{}', 1024, 0) = pdDeepOnly, 'unknown method');
  WriteLn('Passive policy checks: ', Checks);
end.
