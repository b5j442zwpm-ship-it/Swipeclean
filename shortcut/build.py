"""Generates the unsigned Swipeclean shortcut (XML plist). See the comment above the actions."""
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

# Two modes, chosen by the JSON the web page sends:
#
# {"load": "1", "from", "to"}  Find Photos taken in that period (oldest first, images
#                only, up to BATCH), then for each photo: its Date Taken from the library + a small JPEG,
#                copied to the clipboard as "yyyy-MM-dd HH:mm:ss|<base64>#...".
#                The page reads that, and you swipe in the page.
#                (Photos picked in Safari itself are re-encoded and stamped with the
#                time they were picked, so the page can't identify them on its own.)
#
# {"from", "to", "times", "ranges"}  Delete the photos you swiped left: search the
#                short windows in "ranges", keep those whose Date Taken (same format as
#                above, so it always matches) is in "times", Delete Photos.

dict_u = uid()
actions.append(action("detect.dictionary", UUID=dict_u, WFInput=att({"Type": "ExtensionInput"})))

BATCH = 40  # photos per load; the page asks for the next batch after the last one

load_u = uid()
actions.append(action("getvalueforkey", UUID=load_u, WFDictionaryKey="load", WFInput=att(out(dict_u, "Dictionary"))))
pick_g = uid()
actions.append(action("conditional", GroupingIdentifier=pick_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(out(load_u, "Dictionary Value"))}))

for key, name in (("from", "LFrom"), ("to", "LTo")):
    u = uid(); d = uid()
    actions.append(action("getvalueforkey", UUID=u, WFDictionaryKey=key, WFInput=att(out(dict_u, "Dictionary"))))
    actions.append(action("detect.date", UUID=d, WFInput=att(out(u, "Dictionary Value"))))
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(d, "Dates"))))

# start the list with a marker so "Combine" never gets an empty variable (0 photos found)
st_u = uid()
actions.append(action("gettext", UUID=st_u, WFTextActionText="start"))
actions.append(action("setvariable", WFVariableName="Recs", WFInput=att(out(st_u, "Text"))))

sel_u = uid()
actions.append(action(
    "filter.photos",
    UUID=sel_u,
    WFContentItemLimitEnabled=True,
    WFContentItemLimitNumber=float(BATCH),
    WFContentItemSortProperty="Date Taken",
    WFContentItemSortOrder="Oldest First",
    WFContentItemFilter={
        "Value": {
            "WFActionParameterFilterPrefix": 1,
            "WFContentPredicateBoundedDate": False,
            "WFActionParameterFilterTemplates": [
                {
                    "Bounded": True,
                    "Operator": 1003,
                    "Property": "Date Taken",
                    "Removable": True,
                    "Values": {"Date": tokstr(var("LFrom")), "AnotherDate": tokstr(var("LTo")), "Unit": 4},
                },
                {
                    "Operator": 4,
                    "Property": "Media Type",
                    "Removable": True,
                    "Values": {"Enumeration": {"Value": "Image", "WFSerializationType": "WFStringSubstitutableState"}},
                },
            ],
        },
        "WFSerializationType": "WFContentPredicateTableTemplate",
    },
))
pr_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=pr_g, WFControlFlowMode=0,
                      WFInput=att(out(sel_u, "Photos"))))
f_u = uid()
actions.append(action("format.date", UUID=f_u, WFDateFormatStyle="Custom", WFDateFormat="yyyy-MM-dd HH:mm:ss",
                      WFDate=tokstr(var("Repeat Item", "Date Taken"))))
r_u = uid()
actions.append(action("image.resize", UUID=r_u, WFImage=att(var("Repeat Item")), WFImageResizeWidth="400"))
c_u = uid()
actions.append(action("image.convert", UUID=c_u, WFInput=att(out(r_u, "Resized Image")), WFImageFormat="JPEG",
                      WFImageCompressionQuality=0.5, WFImagePreserveMetadata=False))
b_u = uid()
actions.append(action("base64encode", UUID=b_u, WFInput=att(out(c_u, "Converted Image")),
                      WFEncodeMode="Encode", WFBase64LineBreakMode="None"))
t_u = uid()
actions.append(action("gettext", UUID=t_u, WFTextActionText={
    "Value": {"string": "\ufffc|\ufffc", "attachmentsByRange": {"{0, 1}": out(f_u, "Formatted Date"), "{2, 1}": out(b_u, "Base64 Encoded")}},
    "WFSerializationType": "WFTextTokenString"}))
actions.append(action("appendvariable", WFVariableName="Recs", WFInput=att(out(t_u, "Text"))))
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=pr_g, WFControlFlowMode=2))
j_u = uid()
actions.append(action("text.combine", UUID=j_u, text=att(var("Recs")), WFTextSeparator="Custom", WFTextCustomSeparator="#"))
actions.append(action("setclipboard", WFInput=att(out(j_u, "Combined Text"))))
# The shortcut's output goes back to the page in the return URL (x-success ...&result=),
# so end with a tiny output instead of the whole photo list.
actions.append(action("output", WFOutput={"Value": {"string": "ok"}, "WFSerializationType": "WFTextTokenString"},
                      WFNoOutputSurfaceBehavior="Do Nothing"))

actions.append(action("conditional", GroupingIdentifier=pick_g, WFControlFlowMode=1))

for key, name in (("from", "From"), ("to", "To"), ("times", "Times"), ("ranges", "Ranges")):
    u = uid()
    actions.append(action("getvalueforkey", UUID=u, WFDictionaryKey=key, WFInput=att(out(dict_u, "Dictionary"))))
    src = out(u, "Dictionary Value")
    if name in ("From", "To"):
        d = uid()
        actions.append(action("detect.date", UUID=d, WFInput=att(src)))
        src = out(d, "Dates")
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(src)))


def find_between(a, b):
    """Find Photos whose Date Taken is between variables a and b."""
    u = uid()
    actions.append(action(
        "filter.photos",
        UUID=u,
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
                    "Values": {"Date": tokstr(var(a)), "AnotherDate": tokstr(var(b)), "Unit": 4},
                }],
            },
            "WFSerializationType": "WFContentPredicateTableTemplate",
        },
    ))
    return u


# The page sends "ranges": short windows around the marked photos ("from~to|from~to").
# Searching only those windows keeps the loop below small, instead of walking every
# photo between the oldest and newest marked one (which froze with many photos).
sp_u = uid()
actions.append(action("text.split", UUID=sp_u, WFTextSeparator="Custom", WFTextCustomSeparator="|",
                      text=tokstr(var("Ranges"))))
rr_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rr_g, WFControlFlowMode=0,
                      WFInput=att(out(sp_u, "Split Text"))))
ab_u = uid()
actions.append(action("text.split", UUID=ab_u, WFTextSeparator="Custom", WFTextCustomSeparator="~",
                      text=tokstr(var("Repeat Item"))))
for which, name in (("First Item", "RFrom"), ("Last Item", "RTo")):
    g = uid(); d = uid()
    actions.append(action("getitemfromlist", UUID=g, WFItemSpecifier=which, WFInput=att(out(ab_u, "Split Text"))))
    actions.append(action("detect.date", UUID=d, WFInput=att(out(g, "Item from List"))))
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(d, "Dates"))))
f_u = find_between("RFrom", "RTo")
actions.append(action("appendvariable", WFVariableName="Cand", WFInput=att(out(f_u, "Photos"))))
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rr_g, WFControlFlowMode=2))

rep_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=0,
                      WFInput=att(var("Cand"))))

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
actions.append(action("count", UUID=c1, WFCountType="Items", Input=att(var("Cand"))))
actions.append(action("count", UUID=c2, WFCountType="Items", Input=att(var("ToDelete"))))
actions.append(action("alert", WFAlertActionTitle="Swipeclean", WFAlertActionCancelButtonShown=True,
    WFAlertActionMessage={"Value": {"string": "נבדקו \ufffc תמונות בין \ufffc ל-\ufffc.\nמתוכן \ufffc תואמות למה שסימנת ויימחקו.",
        "attachmentsByRange": dict(zip(
            ["{%d, 1}" % i for i, ch in enumerate("נבדקו \ufffc תמונות בין \ufffc ל-\ufffc.\nמתוכן \ufffc תואמות למה שסימנת ויימחקו.") if ch == "\ufffc"],
            [out(c1, "Count"), var("From"), var("To"), out(c2, "Count")]))},
        "WFSerializationType": "WFTextTokenString"}))
actions.append(action("deletephotos", photos=att(var("ToDelete"))))

actions.append(action("conditional", UUID=uid(), GroupingIdentifier=pick_g, WFControlFlowMode=2))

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
