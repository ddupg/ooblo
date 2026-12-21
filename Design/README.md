# Design assets

Keep editable artwork and interaction references here. Runtime assets belong in
`Ooblo/Resources`. Use fictional account and notification data in mockups.

## Menu bar

The [editable artwork](wordmark-and-menu-bar.svg) contains the wordmark and
menu bar icons. The AppKit renderer uses the same 28 × 20 pt canvas, transparent
eye cutouts, and orange unread dot. Update the artwork and the renderer together
if the geometry changes.

![Rendered menu bar states in light and dark appearances](menu-bar-states.png)

To exercise the menu bar without an account, launch a Debug build with
`--menu-bar-demo`. Open the popover to access the simulated events.

| Action | Expected menu bar behavior |
| --- | --- |
| Launch with no unread items | Closed eyes and no count |
| Add Unread | Open eyes, orange dot, and the updated total |
| Mention | The right eye blinks once, then opens |
| Sync | The eyes look left and right once, then return to the resting state |
| Go Offline | Horizontal lines replace the pupils. The unread total is retained |
| Go Online | The icon returns to the current unread state |
| Mark One Read | The count decreases. Reading the last item restores the closed eyes |

Repeat in the light and dark menu bar. Click the menu bar item or click outside
the popover to close it. Reopen it to check that the unread count persists and
use **Quit Ooblo** to exit.
