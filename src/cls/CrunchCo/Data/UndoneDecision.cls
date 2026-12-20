/// A decision of Sam's that was taken back (CrunchCo.Brief.ReopenIssue): what was decided, by whom, and who undid it. One row per undo, kept until the next data reload.
/// SCO's issue cannot hold this: its resolution note is written again when the issue is closed again. UTC timestamps.
Class CrunchCo.Data.UndoneDecision Extends %Persistent
{

Property issueId As %String(MAXLEN = 128) [ Required ];

Property objectType As %String(MAXLEN = 128);

Property objectId As %String(MAXLEN = 128);

Property note As %String(MAXLEN = 512);

Property decidedBy As %String(MAXLEN = 128);

Property decidedAt As %TimeStamp;

/// Purchase order the decision had created, removed by the undo.
Property purchaseOrder As %String(MAXLEN = 256);

Property undoneBy As %String(MAXLEN = 128);

Property undoneAt As %TimeStamp;

}
