on run argv
	set winPart to item 1 of argv
	set out to ""
	tell application "System Events"
		tell process "GitHubMonitor"
			set w to first window whose name contains winPart
			set frontier to {w}
			set depth to 0
			repeat while (count of frontier) > 0 and depth < 16
				set nextLevel to {}
				repeat with e in frontier
					try
						set r to (role of e as text)
						if r is in {"AXButton", "AXRadioButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton"} then
							set h to ""
							try
								set h to (help of e as text)
							end try
							set t to ""
							try
								set t to (title of e as text)
							end try
							set out to out & depth & "  " & r & "  title=" & t & "  help=" & h & linefeed
						end if
					end try
					try
						set nextLevel to nextLevel & (UI elements of e)
					end try
				end repeat
				set frontier to nextLevel
				set depth to depth + 1
			end repeat
		end tell
	end tell
	return out
end run
