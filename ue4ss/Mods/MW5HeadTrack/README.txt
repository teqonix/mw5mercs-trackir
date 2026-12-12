MW5HeadTrack 1.0.0 - TrackIR / opentrack head tracking for MechWarrior 5: Mercenaries
=====================================================================================
by Claude (Anthropic)

Six-axis head tracking (yaw, pitch, roll, lean forward/back, side, up/down), the
way DCS and other flight sims do it: the view moves independently of the mech
and your stick/mouse keeps full torso control at all times. The game's own free
look is not used.

Tested: MW5 v1.15, TrackIR 5, 2026-10-27.


INSTALL
-------
1. Close the game.
2. Extract the archive into the game's main folder (the one that contains the
   MW5Mercs folder). It adds:
     MW5Mercs\Binaries\Win64\dwmapi.dll              UE4SS loader
     MW5Mercs\Binaries\Win64\ue4ss\                  UE4SS + this mod
3. Start TrackIR or opentrack before the game.

Already use UE4SS? Download the "mod only" file instead and extract it the
same way. Note: the STABLE UE4SS 3.0.1 release crashes on MW5 1.15 ("PS scan
timed out"); the build bundled here (3.0.1 Beta, git cdbc0b66) works.

Game Pass / Microsoft Store versions usually do not allow UE4SS. Untested on
Epic.


TRACKER SETUP
-------------
TrackIR:   MW5 has no TrackIR profile, so the mod uses profile ID 13302, which
           appears in the TrackIR software as "Freespace 2". Edit THAT profile.
           Keep the yaw and pitch curves close to a straight line - steep
           curves make the view whip to the edges. A different ID can be set
           under [TrackIR] in MW5HeadTrack.ini.
opentrack: output "freetrack 2.0 Enhanced". If opentrack's own TrackIR
           emulation is installed, the mod uses that instead; both work.


KEYS
----
  F7          head tracking on/off
  F9          recenter
  F10 / F11   invert pitch / yaw
  Shift+F10   invert roll
  Shift+F11   invert sideways lean
  F8          write camera diagnostics to ue4ss\UE4SS.log
Inverts are saved to MW5HeadTrack.ini automatically.


SETTINGS - MW5HeadTrack.ini (this folder)
-----------------------------------------
  YawScale / PitchScale / RollScale   sensitivity; negative = inverted
  XScale / YScale / ZScale            lean: cm of eye movement per cm of head
                                      movement; 0 turns that axis off
  MaxYaw / MaxPitch / MaxRoll         degree limits
  MaxX / MaxY / MaxZ                  lean limits in cm (keeps your eye inside
                                      the cockpit)
Restart the game after editing.


TROUBLESHOOTING
---------------
No movement:
  - Is TrackIR/opentrack running, and (TrackIR) is the "Freespace 2" profile
    active when the game is running?
  - ue4ss\UE4SS.log: look for [MW5HeadTrack] lines.
  - trackbridge.log in this folder (or %TEMP%\MW5HeadTrack_trackbridge.log)
    shows which tracker was found.
An axis goes the wrong way: use the invert keys above.
Game will not start: delete MW5Mercs\Binaries\Win64\dwmapi.dll (disables UE4SS).


UNINSTALL
---------
Delete ue4ss\Mods\MW5HeadTrack. To remove UE4SS too, delete
MW5Mercs\Binaries\Win64\dwmapi.dll and the ue4ss folder.


HOW IT WORKS
------------
trackbridge.dll reads TrackIR (NPClient64.dll) or FreeTrack shared memory. The
Lua script moves the camera manager's tick to after the engine's camera update
and, just before rendering, rotates/offsets the finished view by your head pose.
The game never sees the head pose, so torso, aiming and controls are untouched.
Source code: the "source" optional file on the Nexus page.


LICENCE
-------
Free to use, modify and share, with credit. See LICENSE.txt. UE4SS is MIT
licensed (UE4SS-LICENSE.txt).
