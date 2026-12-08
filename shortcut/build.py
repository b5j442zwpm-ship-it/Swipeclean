"""Generates the unsigned Swipeclean shortcut (XML plist).

The web app passes JSON {"from": "...", "to": "...", "times": "t1|t2|..."} as
shortcut input (or on the clipboard). The shortcut finds photos taken between
from and to, keeps those whose capture time (yyyy-MM-dd HH:mm:ss) is in times,
and deletes them. iOS asks for confirmation before deleting.
"""
import plistlib
import sys
import uuid

OBJ = "￼"


def uid():
    return str(uuid.uuid4()).upper()


def att(value):
    return {"Value": value, "WFSerializationType": "WFTextTokenAttachment"}


def tokstr(value):
    return {
        "Value": {"string": OBJ, "attachmentsByRange": {"{0, 1}": value}},
        "WFSerializationType": "WFTextTokenString",
    }


def out(u, name):
    return {"Type": "ActionOutput", "OutputUUID": u, "OutputName": name}


def var(name, prop=None):
    v = {"Type": "Variable", "VariableName": name}
    if prop:
        v["Aggrandizements"] = [{"Type": "WFPropertyVariableAggrandizement", "PropertyName": prop}]
    return v


def action(ident, **params):
    return {"WFWorkflowActionIdentifier": "is.workflow.actions." + ident, "WFWorkflowActionParameters": params}


actions = []

dict_u = uid()
actions.append(action("detect.dictionary", UUID=dict_u, WFInput=att({"Type": "ExtensionInput"})))

# {"ping": "1"} = installation test from the web app: just confirm and stop.
ping_u = uid()
actions.append(action("getvalueforkey", UUID=ping_u, WFDictionaryKey="ping", WFInput=att(out(dict_u, "Dictionary"))))
ping_g = uid()
actions.append(action("conditional", GroupingIdentifier=ping_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(out(ping_u, "Dictionary Value"))}))
actions.append(action("alert", WFAlertActionTitle="Swipeclean ✓", WFAlertActionCancelButtonShown=False,
                      WFAlertActionMessage="קיצור הדרך מותקן ועובד. אפשר לחזור לאתר."))
actions.append(action("conditional", GroupingIdentifier=ping_g, WFControlFlowMode=1))

for key, name in (("from", "From"), ("to", "To"), ("times", "Times")):
    u = uid()
    actions.append(action("getvalueforkey", UUID=u, WFDictionaryKey=key, WFInput=att(out(dict_u, "Dictionary"))))
    src = out(u, "Dictionary Value")
    if name != "Times":
        d = uid()
        actions.append(action("detect.date", UUID=d, WFInput=att(src)))
        src = out(d, "Dates")
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(src)))

find_u = uid()
actions.append(action(
    "filter.photos",
    UUID=find_u,
    WFContentItemLimitEnabled=False,
    WFContentItemFilter={
        "Value": {
            "WFActionParameterFilterPrefix": 1,
            "WFContentPredicateBoundedDate": False,
            "WFActionParameterFilterTemplates": [{
                "Bounded": True,
                "Operator": 1003,
                "Property": "Date Taken",
                "Removable": True,
                "Values": {"Date": tokstr(var("From")), "AnotherDate": tokstr(var("To")), "Unit": 4},
            }],
        },
        "WFSerializationType": "WFContentPredicateTableTemplate",
    },
))

rep_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=0,
                      WFInput=att(out(find_u, "Photos"))))

fmt_u = uid()
actions.append(action("format.date", UUID=fmt_u, WFDateFormatStyle="Custom",
                      WFDateFormat="yyyy-MM-dd HH:mm:ss",
                      WFDate=tokstr(var("Repeat Item", "Date Taken"))))

if_g = uid()
actions.append(action("conditional", GroupingIdentifier=if_g, WFControlFlowMode=0, WFCondition=99,
                      WFInput={"Type": "Variable", "Variable": att(var("Times"))},
                      WFConditionalActionString=tokstr(out(fmt_u, "Formatted Date"))))
actions.append(action("appendvariable", WFVariableName="ToDelete", WFInput=att(var("Repeat Item"))))
actions.append(action("conditional", GroupingIdentifier=if_g, WFControlFlowMode=1))
actions.append(action("conditional", UUID=uid(), GroupingIdentifier=if_g, WFControlFlowMode=2))

actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=2))

c1 = uid(); c2 = uid()
actions.append(action("count", UUID=c1, WFCountType="Items", Input=att(out(find_u, "Photos"))))
actions.append(action("count", UUID=c2, WFCountType="Items", Input=att(var("ToDelete"))))
actions.append(action("alert", WFAlertActionTitle="Swipeclean", WFAlertActionCancelButtonShown=True,
    WFAlertActionMessage={"Value": {"string": "נמצאו \ufffc תמונות בטווח \ufffc עד \ufffc.\nמתוכן \ufffc תואמות למה שסימנת ויימחקו.",
        "attachmentsByRange": dict(zip(
            ["{%d, 1}" % i for i, ch in enumerate("נמצאו \ufffc תמונות בטווח \ufffc עד \ufffc.\nמתוכן \ufffc תואמות למה שסימנת ויימחקו.") if ch == "\ufffc"],
            [out(c1, "Count"), var("From"), var("To"), out(c2, "Count")]))},
        "WFSerializationType": "WFTextTokenString"}))
actions.append(action("deletephotos", photos=att(var("ToDelete"))))
actions.append(action("conditional", UUID=uid(), GroupingIdentifier=ping_g, WFControlFlowMode=2))

shortcut = {
    "WFWorkflowClientVersion": "2605.0.5",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59446},
    "WFWorkflowImportQuestions": [],
    "WFWorkflowTypes": [],
    "WFWorkflowHasOutputFallback": False,
    "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowInputContentItemClasses": [
        "WFStringContentItem", "WFDictionaryContentItem", "WFURLContentItem", "WFGenericFileContentItem",
    ],
    "WFWorkflowNoInputBehavior": {"Name": "WFWorkflowNoInputBehaviorGetClipboard", "Parameters": {}},
    "WFWorkflowOutputContentItemClasses": [],
    "WFQuickActionSurfaces": [],
    "WFWorkflowActions": actions,
}

with open(sys.argv[1], "wb") as f:
    plistlib.dump(shortcut, f, fmt=plistlib.FMT_XML)
