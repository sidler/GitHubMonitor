on run argv
	set winPart to item 1 of argv
	set wantHelp to item 2 of argv
	set wanted to 1
	if (count of argv) > 2 then set wanted to (item 3 of argv) as integer
	tell application "System Events"
		tell process "GitHubMonitor"
			set w to first window whose name contains winPart
			set frontier to {w}
			set depth to 0
			set hits to 0
			repeat while (count of frontier) > 0 and depth < 18
				set nextLevel to {}
				repeat with e in frontier
					try
						if (role of e as text) is in {"AXButton", "AXRadioButton", "AXCheckBox"} then
							set h to ""
							try
								set h to (help of e as text)
							end try
							if h contains wantHelp then
								set hits to hits + 1
								if hits is wanted then
									perform action "AXPress" of e
									return "pressed at depth " & depth
								end if
							end if
						end if
					end try
					try
						set nextLevel to nextLevel & (UI elements of e)
					end try
				end repeat
				set frontier to nextLevel
				set depth to depth + 1
			end repeat
			return "not found"
		end tell
	end tell
end run
