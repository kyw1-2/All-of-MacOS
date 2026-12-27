# 9.6.0 — four tools for one moment

Items 1 to 4 of the specification for new utilities. Items 5 to 8 ask for checks of permissions and performance first and are not in this version. References: [AOM-9.6.0-UI-References.md](AOM-9.6.0-UI-References.md).

| Tool | Where | What it does | What it never does |
| --- | --- | --- | --- |
| Recent Files | The panel beside an Open dialog | Lists the four newest finished downloads and screenshots of the last week; a press selects one in the dialog | Presses Open, Attach or Upload |
| Focus Window Left, Right, Above, Below | Automation actions and the launcher | Brings the keyboard to the window that lies that way, on this display and Space | Moves a window or opens an app |
| Find on Screen | The launcher | Reads the front window once, marks every match, "2 of 7", next and previous | Clicks, scrolls, copies or keeps the picture |
| Cover Faces | The screenshot editor | Puts a solid cover on each face found on this Mac | Says that a picture is safe |

## Measured

- Go to Folder with a file's own path and Return selects the file and leaves the dialog open: macOS 15 and 27, in the icon, list and column views.
- The dialog tells the path of what is selected, so "Selected" is said only after it was seen (17 to 75 ms). The icon view of macOS 27 selects the file too but doesn't tell; there the panel says where it went and asks to check that the file is selected.
- A dialog doesn't tell whether it takes a type of file, or only folders. The panel can't say so beforehand.
- Vision found the three faces in a public group photo on both systems. Large pictures are also looked at in parts, for small faces in a video call.

## States

- **Recent Files**: nothing to offer, no section. Two files of one name show their folder. A file that was moved or replaced meanwhile is refused with the reason.
- **Focus**: no window that way is a short notice.
- **Find on Screen**: reading, "2 of 7", "No matches", "Window changed" with Refresh, "Couldn't read it" with Refresh. A click, a scroll, a key in the window or a move of it takes the marks away.
- **Cover Faces**: covers are ordinary objects, one Undo for all. With none found it says that some can be missed.

No decompiled code, constant, string or icon was used.
