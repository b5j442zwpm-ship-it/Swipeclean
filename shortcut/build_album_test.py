"""One-photo test of Photos' "Add Photos To Album" action (iOS 18+ App Intent).

Find Photos (newest, 1) → Add Photos To Album. The album is asked once when the
shortcut is added (import question). If this works without making a copy, the
main Swipeclean shortcut can put right-swiped photos in that album."""
import plistlib
import sys
import uuid


def uid():
    return str(uuid.uuid4()).upper()


find_u = uid()
actions = [
    {
        "WFWorkflowActionIdentifier": "is.workflow.actions.filter.photos",
        "WFWorkflowActionParameters": {
            "UUID": find_u,
            "WFContentItemSortProperty": "Date Taken",
            "WFContentItemSortOrder": "Latest First",
            "WFContentItemLimitEnabled": True,
            "WFContentItemLimitNumber": 1.0,
        },
    },
    {
        "WFWorkflowActionIdentifier": "com.apple.mobileslideshow.AddAssetsToAlbumIntent",
        "WFWorkflowActionParameters": {
            "UUID": uid(),
            "AppIntentDescriptor": {
                "BundleIdentifier": "com.apple.mobileslideshow",
                "Name": "Photos",
                "TeamIdentifier": "0000000000",
                "AppIntentIdentifier": "AddAssetsToAlbumIntent",
            },
            "assets": {
                "Value": {"Type": "ActionOutput", "OutputUUID": find_u, "OutputName": "Photos"},
                "WFSerializationType": "WFTextTokenAttachment",
            },
        },
    },
    {
        "WFWorkflowActionIdentifier": "is.workflow.actions.alert",
        "WFWorkflowActionParameters": {
            "WFAlertActionTitle": "Swipeclean",
            "WFAlertActionMessage": "התמונה האחרונה נוספה לאלבום. בדוק באפליקציית תמונות שהיא באלבום ושלא נוצר לה עותק.",
            "WFAlertActionCancelButtonShown": False,
        },
    },
]

shortcut = {
    "WFWorkflowClientVersion": "2605.0.5",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59446},
    "WFWorkflowImportQuestions": [
        {"ActionIndex": 1, "Category": "Parameter", "ParameterKey": "album",
         "Text": "לאיזה אלבום להכניס את התמונות?", "DefaultValue": None},
    ],
    "WFWorkflowTypes": [],
    "WFWorkflowHasOutputFallback": False,
    "WFWorkflowHasShortcutInputVariables": False,
    "WFWorkflowInputContentItemClasses": [],
    "WFWorkflowOutputContentItemClasses": [],
    "WFQuickActionSurfaces": [],
    "WFWorkflowActions": actions,
}
# plistlib can't write None
shortcut["WFWorkflowImportQuestions"][0].pop("DefaultValue")

with open(sys.argv[1], "wb") as f:
    plistlib.dump(shortcut, f, fmt=plistlib.FMT_XML)
