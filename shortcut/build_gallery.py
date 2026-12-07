"""Generates "Swipeclean Gallery": reviews the whole library inside Shortcuts.

Asks for a year and a month, takes the photos of that month (oldest first),
shows each one full screen (Quick Look), then asks Keep / Delete / Done.
Photos marked Delete are deleted at the end (iOS asks for confirmation).
"""
import plistlib
import sys

from build import action, att, out, tokstr, uid, var

KEEP, DELETE, DONE = "✅ להשאיר", "🗑 למחוק", "⏹ סיימתי – למחוק את מה שסימנתי"

actions = []

def pick(items, prompt, name):
    t = uid(); sp = uid(); ch = uid()
    actions.append(action("gettext", UUID=t, WFTextActionText="\n".join(items)))
    actions.append(action("text.split", UUID=sp, WFTextSeparator="New Lines", text=att(out(t, "Text"))))
    actions.append(action("choosefromlist", UUID=ch, WFChooseFromListActionPrompt=prompt,
                          WFInput=att(out(sp, "Split Text"))))
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(ch, "Chosen Item"))))


pick([str(y) for y in range(2026, 2004, -1)], "באיזו שנה?", "Year")
pick([f"{m:02d}" for m in range(1, 13)], "איזה חודש? (01 = ינואר)", "Month")

start_u = uid()
actions.append(action("gettext", UUID=start_u, WFTextActionText={
    "Value": {"string": "\ufffc-\ufffc-01 00:00:00",
              "attachmentsByRange": {"{0, 1}": var("Year"), "{2, 1}": var("Month")}},
    "WFSerializationType": "WFTextTokenString"}))
actions.append(action("setvariable", WFVariableName="Start", WFInput=att(out(start_u, "Text"))))

adj_u = uid()
actions.append(action("adjustdate", UUID=adj_u, WFAdjustOperation="Add",
                      WFDate=tokstr(var("Start")),
                      WFDuration={"Value": {"Unit": "months", "Magnitude": "1"},
                                  "WFSerializationType": "WFQuantityFieldValue"}))
actions.append(action("setvariable", WFVariableName="End", WFInput=att(out(adj_u, "Adjusted Date"))))

find_u = uid()
actions.append(action(
    "filter.photos",
    UUID=find_u,
    WFContentItemLimitEnabled=False,
    WFContentItemSortProperty="Date Taken",
    WFContentItemSortOrder="Oldest First",
    WFContentItemFilter={
        "Value": {
            "WFActionParameterFilterPrefix": 1,
            "WFContentPredicateBoundedDate": False,
            "WFActionParameterFilterTemplates": [{
                "Bounded": True,
                "Operator": 1003,
                "Property": "Date Taken",
                "Removable": True,
                "Values": {"Date": tokstr(var("Start")), "AnotherDate": tokstr(var("End")), "Unit": 4},
            }],
        },
        "WFSerializationType": "WFContentPredicateTableTemplate",
    },
))

rep_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=0,
                      WFInput=att(out(find_u, "Photos"))))

actions.append(action("previewdocument", WFInput=att(var("Repeat Item"))))

menu_g = uid()
actions.append(action("choosefrommenu", GroupingIdentifier=menu_g, WFControlFlowMode=0,
                      WFMenuPrompt="מה לעשות עם התמונה?", WFMenuItems=[KEEP, DELETE, DONE]))
actions.append(action("choosefrommenu", GroupingIdentifier=menu_g, WFControlFlowMode=1, WFMenuItemTitle=KEEP))
actions.append(action("choosefrommenu", GroupingIdentifier=menu_g, WFControlFlowMode=1, WFMenuItemTitle=DELETE))
actions.append(action("appendvariable", WFVariableName="ToDelete", WFInput=att(var("Repeat Item"))))
actions.append(action("choosefrommenu", GroupingIdentifier=menu_g, WFControlFlowMode=1, WFMenuItemTitle=DONE))
actions.append(action("deletephotos", photos=att(var("ToDelete"))))
actions.append(action("exit"))
actions.append(action("choosefrommenu", UUID=uid(), GroupingIdentifier=menu_g, WFControlFlowMode=2))

actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=2))
actions.append(action("deletephotos", photos=att(var("ToDelete"))))

shortcut = {
    "WFWorkflowClientVersion": "2605.0.5",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59446},
    "WFWorkflowImportQuestions": [],
    "WFWorkflowTypes": [],
    "WFWorkflowInputContentItemClasses": [],
    "WFWorkflowOutputContentItemClasses": [],
    "WFQuickActionSurfaces": [],
    "WFWorkflowActions": actions,
}

with open(sys.argv[1], "wb") as f:
    plistlib.dump(shortcut, f, fmt=plistlib.FMT_XML)
