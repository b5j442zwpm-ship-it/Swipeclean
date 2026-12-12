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
# {"load": "1", "from", "to"}  Find Photos taken in that period (newest first, images
#                only, up to BATCH), then for each photo: its Date Taken from the library, its file
#                name (IMG_1234) and a small JPEG, copied to the clipboard as
#                "yyyy-MM-dd HH:mm:ss|<name>|<base64>#...".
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

def find_photos(a, b, limit=None):
    """Find Photos: photos and videos whose Date Taken is between variables a and b, newest first.
    Load and delete use this same query, so delete finds exactly what load showed."""
    u = uid()
    params = dict(
        UUID=u,
        WFContentItemLimitEnabled=limit is not None,
        WFContentItemSortProperty="Date Taken",
        WFContentItemSortOrder="Latest First",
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
                        "Values": {"Date": tokstr(var(a)), "AnotherDate": tokstr(var(b)), "Unit": 4},
                    },
                ],
            },
            "WFSerializationType": "WFContentPredicateTableTemplate",
        },
    )
    if limit is not None:
        params["WFContentItemLimitNumber"] = float(limit)
    actions.append(action("filter.photos", **params))
    return u


vt_u = uid(); vd_u = uid()
actions.append(action("gettext", UUID=vt_u, WFTextActionText='{"Video": "1"}'))
actions.append(action("detect.dictionary", UUID=vd_u, WFInput=att(out(vt_u, "Text"))))
actions.append(action("setvariable", WFVariableName="VidDict", WFInput=att(out(vd_u, "Dictionary"))))

sel_u = find_photos("LFrom", "LTo", BATCH)
pr_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=pr_g, WFControlFlowMode=0,
                      WFInput=att(out(sel_u, "Photos"))))
f_u = uid()
actions.append(action("format.date", UUID=f_u, WFDateFormatStyle="Custom", WFDateFormat="yyyy-MM-dd HH:mm:ss",
                      WFDate=tokstr(var("Repeat Item", "Date Taken"))))
# Video? (dictionary lookup + "has any value": the If form known to work on iOS 26)
mv_u = uid()
actions.append(action("getvalueforkey", UUID=mv_u, WFDictionaryKey=tokstr(var("Repeat Item", "Media Type")),
                      WFInput=att(var("VidDict"))))
vid_g = uid()
actions.append(action("conditional", GroupingIdentifier=vid_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(out(mv_u, "Dictionary Value"))}))
# video: date only, no preview (sending the video itself would be far too slow)
tv_u = uid()
actions.append(action("gettext", UUID=tv_u, WFTextActionText={
    "Value": {"string": "\ufffc|\ufffc|V", "attachmentsByRange": {"{0, 1}": out(f_u, "Formatted Date"), "{2, 1}": var("Repeat Item", "Name")}},
    "WFSerializationType": "WFTextTokenString"}))
actions.append(action("appendvariable", WFVariableName="Recs", WFInput=att(out(tv_u, "Text"))))
actions.append(action("conditional", GroupingIdentifier=vid_g, WFControlFlowMode=1))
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
    "Value": {"string": "\ufffc|\ufffc|\ufffc", "attachmentsByRange": {"{0, 1}": out(f_u, "Formatted Date"), "{2, 1}": var("Repeat Item", "Name"), "{4, 1}": out(b_u, "Base64 Encoded")}},
    "WFSerializationType": "WFTextTokenString"}))
actions.append(action("appendvariable", WFVariableName="Recs", WFInput=att(out(t_u, "Text"))))
actions.append(action("conditional", UUID=uid(), GroupingIdentifier=vid_g, WFControlFlowMode=2))
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=pr_g, WFControlFlowMode=2))
j_u = uid()
actions.append(action("text.combine", UUID=j_u, text=att(var("Recs")), WFTextSeparator="Custom", WFTextCustomSeparator="#"))
actions.append(action("setclipboard", WFInput=att(out(j_u, "Combined Text"))))
# The shortcut's output goes back to the page in the return URL (x-success ...&result=),
# so end with a tiny output instead of the whole photo list.
actions.append(action("output", WFOutput={"Value": {"string": "ok"}, "WFSerializationType": "WFTextTokenString"},
                      WFNoOutputSurfaceBehavior="Do Nothing"))

actions.append(action("conditional", GroupingIdentifier=pick_g, WFControlFlowMode=1))

for key, name in (("from", "From"), ("to", "To"), ("tdict", "TDict")):
    u = uid()
    actions.append(action("getvalueforkey", UUID=u, WFDictionaryKey=key, WFInput=att(out(dict_u, "Dictionary"))))
    src = out(u, "Dictionary Value")
    if name in ("From", "To"):
        d = uid()
        actions.append(action("detect.date", UUID=d, WFInput=att(src)))
        src = out(d, "Dates")
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(src)))


# Same query as load, over the span of the photos marked for deletion (the page sends
# from/to a minute around them). That span lies inside one loaded batch, so it is small.
cand_u = find_photos("From", "To")

rep_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=0,
                      WFInput=att(out(cand_u, "Photos"))))

fmt_u = uid()
actions.append(action("format.date", UUID=fmt_u, WFDateFormatStyle="Custom",
                      WFDateFormat="yyyy-MM-dd HH:mm:ss",
                      WFDate=tokstr(var("Repeat Item", "Date Taken"))))

# Is this photo one of the marked ones? Look "<Date Taken>|<file name>" up in "tdict"
# ({"yyyy-MM-dd HH:mm:ss|IMG_1234": "1", ...}). Date + name, not date alone: imported or
# saved photos often share one Date Taken, so the date alone can't tell them apart. and check "has any value". (An If "contains"
# with a text value came through import without its value on iOS 26.)
lk_u = uid()
actions.append(action("getvalueforkey", UUID=lk_u, WFDictionaryKey={
    "Value": {"string": "\ufffc|\ufffc", "attachmentsByRange": {"{0, 1}": out(fmt_u, "Formatted Date"), "{2, 1}": var("Repeat Item", "Name")}},
    "WFSerializationType": "WFTextTokenString"},
                      WFInput=att(var("TDict"))))
if_g = uid()
actions.append(action("conditional", GroupingIdentifier=if_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(out(lk_u, "Dictionary Value"))}))
actions.append(action("appendvariable", WFVariableName="ToDelete", WFInput=att(var("Repeat Item"))))
actions.append(action("conditional", GroupingIdentifier=if_g, WFControlFlowMode=1))
actions.append(action("conditional", UUID=uid(), GroupingIdentifier=if_g, WFControlFlowMode=2))

actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=2))

c1 = uid(); c2 = uid()
actions.append(action("count", UUID=c1, WFCountType="Items", Input=att(out(cand_u, "Photos"))))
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
