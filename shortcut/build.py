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

def open_back():
    """Home-screen web app: the page sends back="webapp://<host>/..." and the shortcut reopens it
    when done (iOS 16.4+ opens the installed web app for webapp:// URLs)."""
    bk = uid()
    actions.append(action("getvalueforkey", UUID=bk, WFDictionaryKey="back", WFInput=att(out(dict_u, "Dictionary"))))
    g = uid()
    actions.append(action("conditional", GroupingIdentifier=g, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(out(bk, "Dictionary Value"))}))
    actions.append(action("openurl", UUID=uid(), WFInput=att(out(bk, "Dictionary Value"))))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=g, WFControlFlowMode=2))


def find_photos(a, b, limit=None, kind=None):
    """Find Photos: photos and videos whose Date Taken is between variables a and b, oldest first (gallery order).
    kind "s": only screenshots. kind "v": only videos, biggest file first.
    Load and delete use this same query, so delete finds exactly what load showed."""
    u = uid()
    templates = [
        {
            "Bounded": True,
            "Operator": 1003,
            "Property": "Date Taken",
            "Removable": True,
            "Values": {"Date": tokstr(var(a)), "AnotherDate": tokstr(var(b)), "Unit": 4},
        },
    ]
    if kind == "s":
        templates.append({"Operator": 4, "Property": "Is a Screenshot", "Removable": True,
                          "Values": {"Bool": True, "Unit": 4}})
    if kind == "v":
        templates.append({"Operator": 4, "Property": "Media Type", "Removable": True,
                          "Values": {"Unit": 4, "Enumeration": {"Value": "Video", "WFSerializationType": "WFStringSubstitutableState"}}})
    params = dict(
        UUID=u,
        WFContentItemLimitEnabled=limit is not None,
        WFContentItemSortProperty="File Size" if kind == "v" else "Date Taken",
        WFContentItemSortOrder="Biggest First" if kind == "v" else "Oldest First",
        WFContentItemFilter={
            "Value": {
                "WFActionParameterFilterPrefix": 1,
                "WFContentPredicateBoundedDate": False,
                "WFActionParameterFilterTemplates": templates,
            },
            "WFSerializationType": "WFContentPredicateTableTemplate",
        },
    )
    if limit is not None:
        params["WFContentItemLimitNumber"] = float(limit)
    actions.append(action("filter.photos", **params))
    return u


def query(a, b, name, SRC):
    """The batch query, by mode: the request (dictionary SRC) has "shots":"1" (screenshots only) or
    "vids":"1" (videos, biggest first), or neither (everything, oldest first). Plain keys without
    dots, so a missing one just has no value. Result in variable `name`."""
    sh = uid()
    actions.append(action("getvalueforkey", UUID=sh, WFDictionaryKey="shots", WFInput=att(SRC)))
    g1 = uid()
    actions.append(action("conditional", GroupingIdentifier=g1, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(out(sh, "Dictionary Value"))}))
    q = find_photos(a, b, BATCH, "s")
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(q, "Photos"))))
    actions.append(action("conditional", GroupingIdentifier=g1, WFControlFlowMode=1))
    vi = uid()
    actions.append(action("getvalueforkey", UUID=vi, WFDictionaryKey="vids", WFInput=att(SRC)))
    g2 = uid()
    actions.append(action("conditional", GroupingIdentifier=g2, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(out(vi, "Dictionary Value"))}))
    q = find_photos(a, b, BATCH, "v")
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(q, "Photos"))))
    actions.append(action("conditional", GroupingIdentifier=g2, WFControlFlowMode=1))
    q = find_photos(a, b, BATCH)
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(q, "Photos"))))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=g2, WFControlFlowMode=2))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=g1, WFControlFlowMode=2))


def emit_load(SRC):
    """Load: Find Photos for the request in dictionary SRC and put the batch on the clipboard."""
    for key, name in (("from", "LFrom"), ("to", "LTo")):
        u = uid(); d = uid()
        actions.append(action("getvalueforkey", UUID=u, WFDictionaryKey=key, WFInput=att(SRC)))
        actions.append(action("detect.date", UUID=d, WFInput=att(out(u, "Dictionary Value"))))
        actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(d, "Dates"))))

    # Inputs from the page (always sent, never empty, so lookups in them can't fail):
    #   allow = {"0":"1",...,"N-1":"1"}  batch size N: a photo is taken while Cnt (photos taken so far) is a key
    #   skipt = "/<Name>|<yyyy-MM-dd HH:mm:ss>/.../"  photos already swiped on the site: passed over.
    #           Text + Match Text, not a dictionary: "Get Dictionary Value" reads a key as a key PATH,
    #           so a file name with a dot (e.g. "1766193992.123") that isn't in the dictionary stops
    #           the shortcut with "Could not evaluate the key path".
    #   vt    = "1" to add a few-second teaser for videos
    #   k     = request id, echoed back so the page never loads an old clipboard
    for key, name in (("allow", "Allow"), ("skipt", "SkipT"), ("vt", "VT"), ("k", "Nonce")):
        u = uid()
        actions.append(action("getvalueforkey", UUID=u, WFDictionaryKey=key, WFInput=att(SRC)))
        actions.append(action("setvariable", WFVariableName=name, WFInput=att(out(u, "Dictionary Value"))))
    n0 = uid()
    actions.append(action("number", UUID=n0, WFNumberActionNumber=0))
    actions.append(action("setvariable", WFVariableName="Cnt", WFInput=att(out(n0, "Number"))))

    # start the list with a marker so "Combine" never gets an empty variable (0 photos found)
    st_u = uid()
    actions.append(action("gettext", UUID=st_u, WFTextActionText={
        "Value": {"string": "start|\ufffc", "attachmentsByRange": {"{6, 1}": var("Nonce")}},
        "WFSerializationType": "WFTextTokenString"}))
    actions.append(action("setvariable", WFVariableName="Recs", WFInput=att(out(st_u, "Text"))))



    vt_u = uid(); vd_u = uid()
    actions.append(action("gettext", UUID=vt_u, WFTextActionText='{"Video": "1"}'))
    actions.append(action("detect.dictionary", UUID=vd_u, WFInput=att(out(vt_u, "Text"))))
    actions.append(action("setvariable", WFVariableName="VidDict", WFInput=att(out(vd_u, "Dictionary"))))

    query("LFrom", "LTo", "Sel", SRC)
    pr_g = uid()
    actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=pr_g, WFControlFlowMode=0,
                          WFInput=att(var("Sel"))))
    # still room in this batch?
    aw_u = uid()
    actions.append(action("getvalueforkey", UUID=aw_u, WFDictionaryKey=tokstr(var("Cnt")), WFInput=att(var("Allow"))))
    aw_g = uid()
    actions.append(action("conditional", GroupingIdentifier=aw_g, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(out(aw_u, "Dictionary Value"))}))
    f_u = uid()
    actions.append(action("format.date", UUID=f_u, WFDateFormatStyle="Custom", WFDateFormat="yyyy-MM-dd HH:mm:ss",
                          WFDate=tokstr(var("Repeat Item", "Date Taken"))))
    actions.append(action("setvariable", WFVariableName="Last", WFInput=att(out(f_u, "Formatted Date"))))
    # already swiped on the site? then pass over it
    kt_u = uid()
    actions.append(action("gettext", UUID=kt_u, WFTextActionText={
        "Value": {"string": "\ufffc|\ufffc", "attachmentsByRange": {"{0, 1}": var("Repeat Item", "Name"), "{2, 1}": out(f_u, "Formatted Date")}},
        "WFSerializationType": "WFTextTokenString"}))
    skp_u = uid()
    actions.append(action("gettext", UUID=skp_u, WFTextActionText={
        "Value": {"string": "\\Q/\ufffc/\\E", "attachmentsByRange": {"{3, 1}": out(kt_u, "Text")}},
        "WFSerializationType": "WFTextTokenString"}))
    sk_u = uid()
    actions.append(action("text.match", UUID=sk_u, WFMatchTextPattern=tokstr(out(skp_u, "Text")),
                          text=tokstr(var("SkipT")), WFMatchTextCaseSensitive=True))
    sk_g = uid()
    actions.append(action("conditional", GroupingIdentifier=sk_g, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(out(sk_u, "Matches"))}))
    actions.append(action("conditional", GroupingIdentifier=sk_g, WFControlFlowMode=1))

    # Video? (dictionary lookup + "has any value": the If form known to work on iOS 26)
    mv_u = uid()
    actions.append(action("getvalueforkey", UUID=mv_u, WFDictionaryKey=tokstr(var("Repeat Item", "Media Type")),
                          WFInput=att(var("VidDict"))))
    vid_g = uid()
    actions.append(action("conditional", GroupingIdentifier=vid_g, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(out(mv_u, "Dictionary Value"))}))
    # video: a small still frame ("Get Images from Input" gives nothing instead of failing)
    e_u = uid()
    actions.append(action("gettext", UUID=e_u, WFTextActionText=""))
    actions.append(action("setvariable", WFVariableName="Poster", WFInput=att(out(e_u, "Text"))))
    gi_u = uid()
    actions.append(action("detect.images", UUID=gi_u, WFInput=att(var("Repeat Item"))))
    fr_g = uid()
    actions.append(action("conditional", GroupingIdentifier=fr_g, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(out(gi_u, "Images"))}))
    vr_u = uid()
    actions.append(action("image.resize", UUID=vr_u, WFImage=att(out(gi_u, "Images")), WFImageResizeWidth="720"))
    vc_u = uid()
    actions.append(action("image.convert", UUID=vc_u, WFInput=att(out(vr_u, "Resized Image")), WFImageFormat="JPEG",
                          WFImageCompressionQuality=0.5, WFImagePreserveMetadata=False))
    vb_u = uid()
    actions.append(action("base64encode", UUID=vb_u, WFInput=att(out(vc_u, "Converted Image")),
                          WFEncodeMode="Encode", WFBase64LineBreakMode="None"))
    actions.append(action("setvariable", WFVariableName="Poster", WFInput=att(out(vb_u, "Base64 Encoded"))))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=fr_g, WFControlFlowMode=2))
    # teaser: short videos (up to 15 s) re-encoded at the smallest size and double speed.
    # Encode Media takes its video in WFMedia; size and speed are fixed menu values (no trim exists
    # without a screen). Longer videos keep only the still frame, so the clipboard stays small.
    te_u = uid()
    actions.append(action("gettext", UUID=te_u, WFTextActionText=""))
    actions.append(action("setvariable", WFVariableName="Teaser", WFInput=att(out(te_u, "Text"))))
    vt_g = uid()
    actions.append(action("conditional", GroupingIdentifier=vt_g, WFControlFlowMode=0, WFCondition=100,
                          WFInput={"Type": "Variable", "Variable": att(var("VT"))}))
    # Duration is a time quantity, whose If needs a number+unit field that doesn't import;
    # Calculate turns it into a plain number of seconds, which compares with a plain number.
    ds_u = uid()
    actions.append(action("math", UUID=ds_u, WFInput=att(var("Repeat Item", "Duration")), WFMathOperation="÷", WFMathOperand=1))
    du_g = uid()
    actions.append(action("conditional", GroupingIdentifier=du_g, WFControlFlowMode=0, WFCondition=0, WFNumberValue=16,
                          WFInput={"Type": "Variable", "Variable": att(out(ds_u, "Calculation Result"))}))
    em_u = uid()
    actions.append(action("encodemedia", UUID=em_u, WFMedia=att(var("Repeat Item")), WFMediaAudioOnly=False,
                          WFMediaSize="640\u00d7480", WFMediaCustomSpeed="2X"))
    tb_u = uid()
    actions.append(action("base64encode", UUID=tb_u, WFInput=att(out(em_u, "Encoded Media")),
                          WFEncodeMode="Encode", WFBase64LineBreakMode="None"))
    actions.append(action("setvariable", WFVariableName="Teaser", WFInput=att(out(tb_u, "Base64 Encoded"))))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=du_g, WFControlFlowMode=2))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=vt_g, WFControlFlowMode=2))
    tvt_u = uid()
    actions.append(action("gettext", UUID=tvt_u, WFTextActionText={
        # ends with the video's File Size as Shortcuts writes it ("48.2 MB"), shown on the card
        "Value": {"string": "\ufffc|\ufffc~\ufffc|V:\ufffc:\ufffc:\ufffc", "attachmentsByRange": {"{0, 1}": out(f_u, "Formatted Date"), "{2, 1}": var("Repeat Index"), "{4, 1}": var("Repeat Item", "Name"), "{8, 1}": var("Poster"), "{10, 1}": var("Teaser"), "{12, 1}": var("Repeat Item", "File Size")}},
        "WFSerializationType": "WFTextTokenString"}))
    actions.append(action("appendvariable", WFVariableName="Recs", WFInput=att(out(tvt_u, "Text"))))
    actions.append(action("conditional", GroupingIdentifier=vid_g, WFControlFlowMode=1))
    r_u = uid()
    actions.append(action("image.resize", UUID=r_u, WFImage=att(var("Repeat Item")), WFImageResizeWidth="720"))
    c_u = uid()
    actions.append(action("image.convert", UUID=c_u, WFInput=att(out(r_u, "Resized Image")), WFImageFormat="JPEG",
                          WFImageCompressionQuality=0.5, WFImagePreserveMetadata=False))
    b_u = uid()
    actions.append(action("base64encode", UUID=b_u, WFInput=att(out(c_u, "Converted Image")),
                          WFEncodeMode="Encode", WFBase64LineBreakMode="None"))
    t_u = uid()
    actions.append(action("gettext", UUID=t_u, WFTextActionText={
        "Value": {"string": "\ufffc|\ufffc~\ufffc|\ufffc", "attachmentsByRange": {"{0, 1}": out(f_u, "Formatted Date"), "{2, 1}": var("Repeat Index"), "{4, 1}": var("Repeat Item", "Name"), "{6, 1}": out(b_u, "Base64 Encoded")}},
        "WFSerializationType": "WFTextTokenString"}))
    actions.append(action("appendvariable", WFVariableName="Recs", WFInput=att(out(t_u, "Text"))))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=vid_g, WFControlFlowMode=2))
    # one more photo taken
    inc_u = uid()
    actions.append(action("math", UUID=inc_u, WFInput=att(var("Cnt")), WFMathOperation="+", WFMathOperand=1))
    actions.append(action("setvariable", WFVariableName="Cnt", WFInput=att(out(inc_u, "Calculation Result"))))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=sk_g, WFControlFlowMode=2))
    actions.append(action("conditional", UUID=uid(), GroupingIdentifier=aw_g, WFControlFlowMode=2))
    actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=pr_g, WFControlFlowMode=2))
    # trailer: how far this run looked, and how many photos the query returned (BATCH = maybe more)
    fc_u = uid()
    actions.append(action("count", UUID=fc_u, WFCountType="Items", Input=att(var("Sel"))))
    en_u = uid()
    actions.append(action("gettext", UUID=en_u, WFTextActionText={
        "Value": {"string": "end|\ufffc|\ufffc", "attachmentsByRange": {"{4, 1}": var("Last"), "{6, 1}": out(fc_u, "Count")}},
        "WFSerializationType": "WFTextTokenString"}))
    actions.append(action("appendvariable", WFVariableName="Recs", WFInput=att(out(en_u, "Text"))))
    j_u = uid()
    actions.append(action("text.combine", UUID=j_u, text=att(var("Recs")), WFTextSeparator="Custom", WFTextCustomSeparator="#"))
    actions.append(action("setclipboard", WFInput=att(out(j_u, "Combined Text"))))


dict_u = uid()
actions.append(action("detect.dictionary", UUID=dict_u, WFInput=att({"Type": "ExtensionInput"})))

BATCH = 400  # photos looked at per run (Find Photos limit); up to N of them are sent to the page

load_u = uid()
actions.append(action("getvalueforkey", UUID=load_u, WFDictionaryKey="load", WFInput=att(out(dict_u, "Dictionary"))))
pick_g = uid()
actions.append(action("conditional", GroupingIdentifier=pick_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(out(load_u, "Dictionary Value"))}))

emit_load(out(dict_u, "Dictionary"))
open_back()
# The shortcut's output goes back to the page in the return URL (x-success ...&result=),
# so end with a tiny output instead of the whole photo list.
actions.append(action("output", WFOutput={"Value": {"string": "ok"}, "WFSerializationType": "WFTextTokenString"},
                      WFNoOutputSurfaceBehavior="Do Nothing"))

actions.append(action("conditional", GroupingIdentifier=pick_g, WFControlFlowMode=1))

for key, name in (("from", "From"), ("to", "To"), ("tlist", "TList")):
    u = uid()
    actions.append(action("getvalueforkey", UUID=u, WFDictionaryKey=key, WFInput=att(out(dict_u, "Dictionary"))))
    src = out(u, "Dictionary Value")
    if name in ("From", "To"):
        d = uid()
        actions.append(action("detect.date", UUID=d, WFInput=att(src)))
        src = out(d, "Dates")
    actions.append(action("setvariable", WFVariableName=name, WFInput=att(src)))


# Nothing from the site (e.g. the shortcut was run by hand from the Shortcuts app, so its
# input is whatever is on the clipboard): say so instead of failing on an empty dictionary.
td_g = uid()
actions.append(action("conditional", GroupingIdentifier=td_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(var("TList"))}))

# Exactly the query that loaded this batch (the page sends its from/to back).
query("From", "To", "Cand", out(dict_u, "Dictionary"))

rep_g = uid()
actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=0,
                      WFInput=att(var("Cand"))))

# Identity = position in this list ~ file name. The page sends back the batch's exact
# query (same period bounds, oldest first, same limit), so position N here is the photo
# that was card N on the site; the file name guards against the gallery having changed.
# No capture times involved.
id_u = uid()
actions.append(action("gettext", UUID=id_u, WFTextActionText={
    "Value": {"string": "\ufffc~\ufffc", "attachmentsByRange": {"{0, 1}": var("Repeat Index"), "{2, 1}": var("Repeat Item", "Name")}},
    "WFSerializationType": "WFTextTokenString"}))
# The page sends the marked photos as one text "|1~IMG_0001|7~IMG_0007|". Match Text finds
# "|<position>~<name>|" in it literally (\\Q...\\E), and simply finds nothing for a photo that
# was kept: unlike a dictionary lookup it can never stop the shortcut with an error.
pt_u = uid()
actions.append(action("gettext", UUID=pt_u, WFTextActionText={
    "Value": {"string": "\\Q|\ufffc|\\E", "attachmentsByRange": {"{3, 1}": out(id_u, "Text")}},
    "WFSerializationType": "WFTextTokenString"}))
lk_u = uid()
actions.append(action("text.match", UUID=lk_u, WFMatchTextPattern=tokstr(out(pt_u, "Text")),
                      text=tokstr(var("TList")), WFMatchTextCaseSensitive=True))
if_g = uid()
actions.append(action("conditional", GroupingIdentifier=if_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(out(lk_u, "Matches"))}))
actions.append(action("appendvariable", WFVariableName="ToDelete", WFInput=att(var("Repeat Item"))))
actions.append(action("conditional", GroupingIdentifier=if_g, WFControlFlowMode=1))
actions.append(action("conditional", UUID=uid(), GroupingIdentifier=if_g, WFControlFlowMode=2))

actions.append(action("repeat.each", UUID=uid(), GroupingIdentifier=rep_g, WFControlFlowMode=2))

actions.append(action("deletephotos", photos=att(var("ToDelete"))))
# The page can ask for the next batch in the same run ("next" = a load request), so after
# deleting you land straight on the next photos: one trip to Shortcuts instead of two.
nx_u = uid()
actions.append(action("getvalueforkey", UUID=nx_u, WFDictionaryKey="next", WFInput=att(out(dict_u, "Dictionary"))))
nx_g = uid()
actions.append(action("conditional", GroupingIdentifier=nx_g, WFControlFlowMode=0, WFCondition=100,
                      WFInput={"Type": "Variable", "Variable": att(out(nx_u, "Dictionary Value"))}))
emit_load(out(nx_u, "Dictionary Value"))
actions.append(action("conditional", UUID=uid(), GroupingIdentifier=nx_g, WFControlFlowMode=2))
open_back()
actions.append(action("conditional", GroupingIdentifier=td_g, WFControlFlowMode=1))
actions.append(action("alert", WFAlertActionTitle="Swipeclean", WFAlertActionCancelButtonShown=False,
                      WFAlertActionMessage="אין כאן מה למחוק. פותחים את אפליקציית Swipeclean, מחליקים, ולוחצים שם על מחיקה. הקיצור הזה רץ משם לבד."))
actions.append(action("conditional", UUID=uid(), GroupingIdentifier=td_g, WFControlFlowMode=2))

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
