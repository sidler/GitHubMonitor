on run argv
	set winPart to item 1 of argv
	set wantRole to "AXScrollArea"
	if (count of argv) > 1 then set wantRole to item 2 of argv
	tell application "System Events"
		tell process "GitHubMonitor"
			set w to first window whose name contains winPart
			set frontier to {w}
			set depth to 0
			repeat while (count of frontier) > 0 and depth < 18
				set nextLevel to {}
				repeat with e in frontier
					try
						if (role of e as text) is wantRole then
							set value of attribute "AXFocused" of e to true
							return "focused " & wantRole & " at depth " & depth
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
