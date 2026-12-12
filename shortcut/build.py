"""Generates the unsigned Swipeclean shortcut (XML plist).

Takes no input. Opens the iPhone photo picker, then deletes the chosen photos,
either all at once or one by one after a full-screen preview (keep / delete).
iOS asks for confirmation before deleting.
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

# Everything happens inside Shortcuts, so nothing depends on matching dates:
# Safari's photo picker re-encodes photos and stamps them with the time they were
# picked, so a list of capture times sent from the web page never matched anything.
# 1. Select Photos (native multi-select grid)
# 2. Either delete them all, or go one by one: full-screen preview, then keep / delete
# 3. Delete Photos (iOS asks for confirmation, photos go to Recently Deleted)
KEEP, DELETE, DONE = "✅ להשאיר", "🗑 למחוק", "⏹ סיימתי – למחוק את מה שסימנתי"
ALL, ONE = "🗑 למחוק את כל מה שבחרתי", "👆 לעבור אחת-אחת (להשאיר / למחוק)"

sel_u = uid()
actions.append(action("selectphoto", UUID=sel_u, WFSelectMultiplePhotos=True))
actions.append(action("setvariable", WFVariableName="Picked", WFInput=att(out(sel_u, "Photos"))))

how_g = uid()
actions.append(action("choosefrommenu", GroupingIdentifier=how_g, WFControlFlowMode=0,
                      WFMenuPrompt="מה לעשות עם התמונות שבחרת?", WFMenuItems=[ALL, ONE]))
actions.append(action("choosefrommenu", GroupingIdentifier=how_g, WFControlFlowMode=1, WFMenuItemTitle=ALL))
actions.append(action("deletephotos", photos=att(var("Picked"))))
actions.append(action("choosefrommenu", GroupingIdentifier=how_g, WFControlFlowMode=1, WFMenuItemTitle=ONE))

rep_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=0,
                      WFInput=att(var("Picked"))))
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

actions.append(action("choosefrommenu", UUID=uid(), GroupingIdentifier=how_g, WFControlFlowMode=2))

shortcut = {
    "WFWorkflowClientVersion": "2605.0.5",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59446},
    "WFWorkflowImportQuestions": [],
    "WFWorkflowTypes": [],
    "WFWorkflowHasOutputFallback": False,
    "WFWorkflowInputContentItemClasses": [],
    "WFWorkflowOutputContentItemClasses": [],
    "WFQuickActionSurfaces": [],
    "WFWorkflowActions": actions,
}

with open(sys.argv[1], "wb") as f:
    plistlib.dump(shortcut, f, fmt=plistlib.FMT_XML)
