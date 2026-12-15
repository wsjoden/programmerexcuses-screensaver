# DevExcusesSaver

A screensaver-style script for Windows that shows a random developer excuse in big text on every monitor while you're away. Excuses come from http://programmingexcuses.com/ It's one PowerShell file and needs no installer and no admin rights.

## Quick start
1. Open powershell in the same folder as the file script then run:
     ```powershell
   powershell -ExecutionPolicy Bypass -File .\DevExcusesSaver.ps1 -Install
   ```
3. This creates a shortcut in your own Startup folder (shell:startup). Run that shortcut once to start it right away.

## Options

Pass options together with `-Install` to save them in the autostart shortcut.
 
| Option | Default | What it does |
| --- | --- | --- |
| `-IdleMinutes` | `3` | Idle time before it starts |
| `-RunMinutes` | `60` | How long it runs before the PC goes to sleep |
| `-RefreshSeconds` | `30` | How often the excuse changes |
| `-OnlinePhotos` | off | Random photo from picsum.photos behind the text. Without it the background is plain dark |
| `-NoSleep` | off | Don't put the PC to sleep when the run time ends |
| `-IgnoreAudio` | off | Don't hold back because of playing sound (useful if you always have music on) |
| `-NoAutoDetect` | off | Turn off all call, sound and fullscreen detection |
| `-Install` | | Create the autostart shortcut |
| `-Uninstall` | | Remove the autostart shortcut |
| `-Stop` | | Stop the running copy |

## Tray icon
 
| Icon | Meaning |
| --- | --- |
| Purple bubble with dots | Active or showing |
| Grey bubble with bars | Paused |
| Amber bubble with "!" | Held back (call, sound or fullscreen app) |
