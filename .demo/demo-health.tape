# The ZDX tour of demo.tape with one difference: the System scene runs the
# health check, which prints no host inventory, instead of the system summary.
# Record it with: just demo health
Output .demo/demo.gif
Require zsh
Require fzf
Require git
Require ttyd
Require ffmpeg

Set Shell "zsh"
Set Theme "Moonlight II"
Set FontFamily "DejaVu Sans Mono"
Set FontSize 18
Set Width 1180
Set Height 700
Set Padding 18
Set Margin 14
Set MarginFill "#11111b"
Set WindowBar Colorful
Set BorderRadius 10
Set Framerate 10
Set TypingSpeed 55ms
Set CursorBlink false
Set WaitTimeout 15s

Hide
Type@0 "exec zsh -f"
Enter
Type@0 'source "$ZDX_DEMO_SOURCE_ROOT/.demo/session.zsh" && _zdx_demo_session || exit $?'
Enter
Wait+Screen /DEMO_READY/
Type@0 "clear"
Enter
Wait+Line /zdx-demo ❯/

# Open on the launcher so the first frame also works as a still image.
Type "zdx"
Enter
Wait+Screen /zdx >/
Wait+Screen /Command: zdx dev/
Show
Sleep 3000ms
Type "sys"
Wait+Screen /Command: zdx sys/
Sleep 1200ms
Enter

# The System menu names the host's platform, then checks the host's health.
Wait+Screen /sys >/
Sleep 3000ms
Type "health"
Wait+Screen /Command: sys-health/
Sleep 1400ms
Enter
Wait+Line /zdx-demo ❯\s*$/
Sleep 4200ms
Hide
Type@0 "_zdx_demo_check $?; demo_status=$?; clear; print -r -- DEMO_SYS_RETURN:$demo_status"
Enter
Wait+Screen /DEMO_SYS_RETURN:0/
Type@0 "clear"
Enter
Wait+Line /zdx-demo ❯/
Show

# The Developer menu reads the project and checks its health.
Sleep 700ms
Type "zdx dev"
Sleep 400ms
Enter
Wait+Screen /dev >/
Sleep 3000ms
Type "health"
Wait+Screen /Command: dev-check-health/
Sleep 1400ms
Enter
Wait+Line /zdx-demo ❯\s*$/
Sleep 4200ms
Hide
Type@0 "_zdx_demo_check $?; demo_status=$?; clear; print -r -- DEMO_DEV_RETURN:$demo_status"
Enter
Wait+Screen /DEMO_DEV_RETURN:0/
Type@0 "_zdx_demo_finish"
Enter
Wait+Screen /DEMO_COMPLETE/
Type@0 "exit"
Enter
