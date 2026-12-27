# Taking the screenshots

Every picture in `Docs/screenshots` and on the project page is taken by
these scripts, from the sample data, in both themes:

```bash
make bundle
Scripts/screenshots/capture.sh light
Scripts/screenshots/capture.sh dark
Scripts/screenshots/tour.sh
```

Each run writes into `Docs/screenshots/<theme>/`, overwriting what is
there. Both themes run the same steps in the same order, so each pair shows
the same thing and the page and the README can pick between them with
`prefers-color-scheme`.

Look at what comes out before committing it. The app moves, and a step that
used to land on the right row will one day land on the one below it.

## Nothing of yours in the frame

The app is started with `--sample`, and with some of your own settings
overridden for the run only — through the argument domain, so nothing is
written back:

| Override | Why |
|---|---|
| `-savedLists ""` | Your lists are your employer's repository names. The seeded three are not. |
| `-fullReviewVoice ""` | The learned voice is a description of how *you* review. |
| `-fullReviewBrief <default>` | Your brief is yours. The default is read out of `FullReview.swift`, so it cannot go stale. |
| Language, text size, layout, columns | So a picture does not depend on how the person taking it reads. |

Some settings are written back by the app as it runs, because taking a
screenshot means resizing a window and pressing buttons: the review
window's saved frame, the unified/side-by-side choice, and the column of
authors. Note them before
a run if you care about them.

## What fights back

**Focus rings.** This Mac has Full Keyboard Access on, and the review
window opens with its title field focused — a blue ring in every capture.
`defocus.applescript` moves the focus onto a scroll area, which draws no
ring. Tabbing does not work: it scrolls the diff as it goes.

**The popover closes.** It goes away the moment anything else takes focus,
and every new shell invocation is something else. It has to be opened,
found and captured inside one run, which is why that part of `capture.sh`
does not use the shared `launch`.

**The system's appearance, not the app's.** `--theme` draws the app's own
windows, but an `NSPopover` and the menu bar strip above it follow the
Mac's appearance. So `menubar.png` is the one capture that needs *System
Settings → Appearance* set to match the theme being taken. Everything else
is right whatever the Mac is set to.

**Sub-issues and the full review need fixtures.** Neither can be
screenshotted from a live account without putting somebody's work on a
public page, so `SampleData` carries an epic with children and one finished
`FullReviewRun`. The run is written with fixed offsets rather than live
dates, so its durations are the same in every capture, and it ends on the
sample pull request's own head commit — on any other, the panel correctly
adds that the pull request has moved on since.

**A name to look up needs files to look through.** The sample's repository
does not exist, so `fixture-clone.sh` makes a small one where the app would
keep its clone. The name is ⌘-clicked by its place on the screen, `MATCHES`
in `capture.sh`: if `usages.png` comes out without a panel, the line has
moved.

**Pixels.** A picture has as many as the display it was taken on. Those in
the repository are from one with two to a point; use one like it, or they
come out blurred on the page.

**`--inspect` does not open an issue's pane.** It works for pull requests.
For issues the script selects the row with the arrow keys instead.

## The pieces

| | |
|---|---|
| `capture.sh` | One theme, every picture. |
| `fixture-clone.sh` | A clone of the sample repository, for looking names up. |
| `tour.sh` | Builds both `tour.gif`s from captures already taken. |
| `common.sh` | Paths, the launch, and the AppleScript wrappers. |
| `tools/windows.swift` | Lists the app's windows on screen with their ids and bounds. |
| `tools/crop.swift` | Cuts a region out of a PNG. |
| `tools/point.swift` | Moves the pointer, and ⌘-clicks. |
| `tools/gif.swift` | Lays PNGs on a ground and writes one looping GIF. |
| `tools/press2.applescript` | Presses a button, radio or checkbox by its help text. |
| `tools/defocus.applescript` | Moves the keyboard focus somewhere that draws no ring. |
| `tools/axdump.applescript` | Lists a window's pressable things — for finding the help text to press by. |

The Swift helpers are compiled into `.build/screenshot-tools` on
first use.
