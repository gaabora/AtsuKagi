// Material Design Icons paths (24 x 24) for the toolbar of the editor. The license is in vendor/shared/packages/ui/MATERIAL-DESIGN-ICONS-LICENSE.
import { mdiApplicationOutline, mdiMonitor, mdiMonitorMultiple, mdiSelectionDrag, mdiArrowTopRight, mdiCheck, mdiContentCopy, mdiContentSaveOutline, mdiCrop, mdiCropFree, mdiCursorDefaultOutline, mdiDeleteOutline, mdiFitToScreenOutline, mdiFormatText, mdiMarker, mdiNumeric1CircleOutline, mdiRectangle, mdiRectangleOutline, mdiRedo, mdiUndo } from "@mdi/js";

export const icons = { select: mdiCursorDefaultOutline, arrow: mdiArrowTopRight, rect: mdiRectangleOutline, text: mdiFormatText, step: mdiNumeric1CircleOutline, marker: mdiMarker, cover: mdiRectangle, crop: mdiCrop, noCrop: mdiCropFree, undo: mdiUndo, redo: mdiRedo, remove: mdiDeleteOutline, fit: mdiFitToScreenOutline, copy: mdiContentCopy, save: mdiContentSaveOutline, done: mdiCheck, areaChosen: mdiSelectionDrag, areaWindow: mdiApplicationOutline, areaMonitor: mdiMonitor, areaScreen: mdiMonitorMultiple };

/** A thin, a medium and a thick line, for the three line widths. These three are our own drawings. */
export const lineIcons = ["M4 11.25h16v1.5H4z", "M4 10.25h16v3.5H4z", "M4 8.5h16v7H4z"];
