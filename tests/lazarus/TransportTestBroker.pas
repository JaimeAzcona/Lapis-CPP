// SPDX-License-Identifier: GPL-2.0-or-later
unit TransportTestBroker;
{$mode delphi}{$H+}
interface
uses SpiderBroker, LspSession;
type
  // Synthetic protocol and transport tests only. Never used by live benchmarks.
  TSyntheticTransportBroker = class(TGraphBroker)
  protected
    function DecidePassive(Session: TLspSession; const Intent: TGraphIntent; Cost: QWord; Slow: Boolean): TPassiveDecision; override;
  end;
implementation
function TSyntheticTransportBroker.DecidePassive(Session: TLspSession; const Intent: TGraphIntent; Cost: QWord; Slow: Boolean): TPassiveDecision;
begin
  if (Session.ServerName = 'Isolation peer') or (Session.ServerName = 'Peer') then Exit(pdEligible);
  Result := inherited DecidePassive(Session, Intent, Cost, Slow);
end;
end.