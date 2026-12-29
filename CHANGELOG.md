# Changelog

What changed in each released version. The app shows this file itself, under
*GitHub Monitor → What's New*.

## Unreleased

- **Code owners among the reviewers** — marked, and first among those whose
  review is still missing.
- **What a merge still needs** — missing code owners and approvals, required
  checks and open conversations, named one by one.
- **Blame from local git** — who wrote a line is read from the app's own clone
  and no longer counts against GitHub's limits.

## 2.21.0

- **Says when there is an update** — once a day, or at once under Settings →
  General, where the daily check can be switched off.

## 2.20.1

- **A new icon** — a branch and a tick.

## 2.20.0

- **Discard a review** — everything written and not sent goes with one press
  on the conversation page.
- **Only what is new since your review** — a pull request pushed to after you
  reviewed it can be narrowed to those changes, and widened again.
- **Full review knows what was already said** — it reads the open and settled
  conversations and your unsent remarks, repeats none of them, and says which
  open points the code now answers.
- **A brief per repository** — what to add to the full review's brief in one
  repository, under Settings → Full Review.
- **Notifications** — switch them on per list under Settings → Lists: new
  review requests and mentions, and reviews and failed checks on your own pull
  requests. A click opens what it is about.
- **Failed checks explain themselves** — a check opens its log, says what went
  wrong, and the failed jobs of GitHub Actions can be run again.
- **Merge when ready** — turn auto-merge on and off, update the branch, and
  switch between draft and ready, from the menu beside *Merge*.
- **Answer where you read it** — comment on issues, pull requests and mentions
  from their pane, and change what you have already sent.
- **Issues to close and assign** — from the pane, without the browser.
- **Any pull request by its link** — ⌘O opens a review of one that is in none
  of your lists, and *Review* does so from a mention. Links beginning
  `githubmonitor://open?url=` do it from outside.
- **Not now** — right-click a pull request to put it off until tomorrow, next
  week or the next push; a line under the list says how many are waiting.
- **Through a review by keyboard** — ⌃⌘↓ and ⌃⌘↑ go to the next open
  conversation, ⌃⌘→ to the next unviewed file, and ⌃⌘V ticks a file and moves
  on.
- **From change to change, and back** — ⌥↓ and ⌥↑ step through the changes of a
  diff, ⌘[ and ⌘] go back to where a jump started and forward again.
- **Definition and usages** — ⌘-click a name in a diff, or press ⌃⌘J, to see
  where it is declared and used in the whole repository.
- **Open a file quickly** — ⇧⌘O finds one by a few letters of its name.
- **Open in your editor** — ⌃⌘E opens the line under the pointer, in a copy of
  the pull request or in your own checkout.
- **Commit by commit** — read one commit or several in a row instead of the
  whole pull request, from the bar over the diff or the list of commits.
- **Hide indentation changes** — lines that only moved sideways are shown as
  unchanged, and can still be remarked on.
- **Generated files folded** — lock files and whatever a tool wrote start
  folded and are not counted in what is left to read.
- **Moved code is marked** — a block taken out in one place and put in at
  another is drawn fainter and says where it came from.
- **What the checks say, at the line** — errors and warnings of the checks stand
  under the code they are about, and are counted in the file tree.
- **Progress in lines** — the diff says how much of it you have read, and so
  does each folder, which can be ticked as a whole.
- **Pictures compared** — before and after, side by side.
- **Who wrote each line** — a column beside the code with author and age, from
  the bar over the diff or with ⌥⌘B.
- **Who last changed this line** — ⌃⌘B names the commit, its author and the
  pull request it came with.
- **Your files in the tree** — a mark on those CODEOWNERS gives to you or to
  one of your teams.
- **How large a pull request is** — in every row, and as an order for a list.
- **Reactions** — see them under a comment, leave one and take it back.
- **Done and unsubscribe** — for a mention, as in GitHub's own inbox.

## 2.19.2

- **⌘F searches the selection** — words selected in the diff become the
  search.

## 2.19.1

- **Syntax colours to choose** — Standard, GitHub, Xcode or Calm, under
  Settings → Diff.
- **More of the code in colour** — class names and constants are told apart
  from the rest.

## 2.19.0

- **Search the whole diff** — ⌘F finds text in every file and its comments;
  the file filter moves to ⌥⌘F.
- **Full review checks the ticket** — it reads the issue the pull request
  resolves and reports requirements the change misses.
- **Browse the whole checkout** — every file of the pull request's commit in
  the tree, to read and to search with ⌘F.
- **A clearer file tree** — an icon per file type, folder icons, and guide
  lines down each level.

## 2.18.0

- **Full review writes in your voice** — *Analyse* in Settings learns your
  tone and what you look for from your last 150 reviews.
- **Hide the files you have already viewed** — the eye beside the file filter.
- **First pass is gone** — *Full review* takes its place in the diff's header.

## 2.17.0

- **Full review reads the whole repository** — checks the pull request out at
  its own commit, so Claude Code can follow callers and tests; remarks, a
  summary and notes on code outside the diff land in your draft.
- **You see what it is doing** — each step with its time, and the file it is
  reading right now.
- **First pass reads the diff alone** — its checkout folder is gone; the code
  around a change is Full review's job.

## 2.16.0

- **A remark in the diff is hard to miss** — a card around the conversation,
  and a mark on the line it is about.
- **Conversations read like conversations** — names at full size, text under
  the name, lines that stop at a readable length; the box you write in matches.

## 2.15.0

- **A remark can cover a block of lines** — drag the plus down the gutter, or
  shift-click the last line.
- **Offer the code instead of describing it** — *Suggest* takes the selected
  lines into a suggestion the author commits with one button.
- **A click in the menu bar opens the review** — not the GitHub page.

## 2.14.0

- **Claude Code can read a diff before you do** — *First pass* proposes
  remarks into your review; nothing is sent.
- **What a first pass asks for is yours to set** — the brief, the language
  the remarks are written in, and a folder of checkouts it may read.
- **The review you are writing is listed on the conversation page** — under
  the file and line each remark hangs on.
- **A remark about the whole pull request can carry a conventional word** —
  the chips now sit above the review's own boxes.

## 2.13.0

- **A folded conversation shows its screenshot** — under the line, without
  opening it.
- **A conversation's line names its subject** — not only the badge above it.
- **`@` completes names in both review boxes** — on the conversation page.

## 2.12.1

- **The conversation is the first file in a review's tree** — what was
  said about the pull request as a whole, the summary each reviewer
  wrote, and two boxes to add your own.
- **The conversation page lists every remark on the diff** — under its
  file and line, open ones first, with a chevron that opens that place
  in the diff.
- **A dismissed review can be asked for again** — a ↻ beside the reviewer
  whose review GitHub set aside.
- **An issue list can be grouped by board** — beside *By repository* and
  *By type*. Needs `read:project`.

## 2.11.0

- **Settings → Account says what each token scope buys and which ones
  your token carries** — ticked, missing, or merely optional. It used to
  be a line of scope names that never said what any of them was for, and
  only while you were signed out did it explain them at all.
- **The boards a ticket sits on get a line each, with their columns
  lined up under one another** — and the column is a badge in the colour
  the board paints it, so "which column is it in on each" is answered by
  looking down one column instead of reading both rows. A board nobody
  has sorted it on says so rather than leaving a gap.
- **An issue's board column can be changed from its pane** — press the
  board chip and pick a column, the way a label is set. **It needs a new
  token:** reading a board is `read:project`, moving something on one is
  the whole `project` scope, so the chip stays a plain chip until you
  mint one. The link in Settings → Account now asks for it.
- **A filter box over the lists and over a review's file tree** —
  Command-F, then part of a title to narrow the pull requests or issues
  in front of you, or part of a path to find a file in a review of two
  hundred.
- **A double-click on a pull request opens it for review** — the same
  thing the button at the end of the row does, by the gesture everybody
  tries first.
- **A linked ticket names the board it sits on and the column it is in** —
  the board with `read:project`, the column with `read:org` as well. Both
  are offered when a token is created, and nothing is asked of GitHub that
  the token in hand cannot answer.
- **A ticket says where it stands, who is on it and which board it is on**
  — three chips over the labels, in the issue's own pane as well as in the
  fold a pull request shows for a ticket it answers. "unassigned" where
  nobody is, since that is an answer too.

## 2.10.0

- **A selected row looks like a selected row anywhere else on the Mac** —
  the system's own highlight, with neighbouring rows merging into one block.
  The selected row goes white throughout; its colours would read at 1.3 to
  one on the fill, and the rows around it keep theirs.
- **Scrolling a large diff no longer stutters.** The patch text arrived as
  an `NSString`, and the cache that makes scrolling cheap is keyed by it —
  so every frame paid a message send per character. One pass of those
  lookups went from 2.9 ms to 0.09 ms.
- **Opening several reviews is a third quicker** — the file lists are asked
  for together rather than one after another. Five tabs went from 2.6 to
  1.8 seconds.
- **Select several pull requests and open a review for each** — Command-click
  or Shift-click in the list, then Shift-⌘R, the button at the foot of the
  window, or the right-click menu. Each opens as a tab of the first, up to
  twelve at a time.
- **The buttons on a row and under the list open the review here**, where
  they used to open the pull request on GitHub. GitHub is a right-click
  away on any row; on a list of pull requests, opening the whole list there
  has gone. The "show details" button went with them — selecting a row
  already opens the pane.
- **Ask somebody else to review, from either sidebar** — a filtered list of
  the repository's people, and a few seconds to take it back afterwards.
- **The branch a pull request lands in is the line you read first**, in
  plain monospace rather than grey text at the end of the branch it came
  from.
- **The issues a pull request answers are in the list's sidebar too**, folded
  the same way as beside the diff, instead of a row of chips behind a popover.

## 2.9.1

- **The Mentions list shows every unread mention, not just the ones that
  landed in the newest fifty notifications** — on a busy account that was
  one mention of fifty-six.

## 2.9.0

- **The ticket a pull request answers is on the strip beside the diff now**,
  folded, with its labels, its text and a way into the list one click away.
- **Reviews given and Time to review count only the months they say they
  do** — colleagues who had not reviewed anything in years were being listed.
- **The menu bar panel's pull request rows are down to what they are read
  for** — no labels, and no reviewer tallies behind the state symbols.

## 2.8.0

- **An issue's sub-issues are listed in its detail pane, with how far
  through them it is** — "6 of 11 done" and a bar, each child with its
  state and its type. Clicking one previews it in the same panel the
  linked pull requests open. Long lists fold after the first twelve.
- **An issue says what it is part of**, with the same preview a click
  away. More issues are somebody's sub-task than have sub-tasks.
- **The issue rows carry the count too**, so a list of epics can be read
  for who is nearly done without opening any of them.
- **Press a label in a list to see only the rows carrying it.** The
  same bargain the legend at the bottom of the window makes: the mark you
  read a row by is the mark you press. What the list is narrowed to is
  named at the top, beside the grouping and the sort, and can be cleared
  from either end — press the label again or the chip at the top. It
  narrows alongside the legend rather than instead of it, so "tagged
  Lloyds and nobody has answered" is one question. Pull request rows
  carry their labels now too, at the right-hand end of the line.
- **The issue rows read like the pull request rows.** What the row is,
  and what has happened to it, on the left; the labels at the far right.
- **An issue with a lot in its detail pane no longer makes the window
  taller.** An epic carrying twenty-two linked pull requests pushed the
  window from 680 points to 2067 and off the bottom of the screen. The
  pane scrolls; it no longer has a say in how tall the window is.
- **A preview no longer stops after four paragraphs.** The panel scrolls
  and can be dragged taller; cutting the text was solving a problem the
  panel already solved, and it cut it at "Hintergrund: no response".
- **A new chart on Trends: how many pull requests stand open, and how
  many of those are still drafts.** Counted at the end of every period
  rather than read off today's flags, so a draft that has since been
  marked ready still counts as the draft it was.
- **The bars under *Reviews given* and *Time to review* now say what
  they mean.** A legend over the rows gives the bar its scale, and names
  the three steps the speed table colours by.
- Opening *Workload* before the token had been read left "No GitHub
  token configured" standing until you pressed *Try again*. It now reads
  the figures as soon as the token arrives.

## 2.7.0

- **Two new views under Workload: who does the reviewing, and how long
  the rest of the team waits.** *Reviews given* ranks people by the pull
  requests they read; *Time to review* by how long an answer takes, with
  the mean, the slow tail and the requests that went unanswered beside
  it. Over 30 days, 90 days or 12 months.
- **All four Workload views are now one table.** Named columns, a bar in
  the row, and a footer under each of them saying how its numbers are
  counted.

## 2.6.0

- **Press a symbol in the legend to show only those rows** — the failing
  checks, the conflicts, the ones still waiting on a reviewer. What the
  list is narrowed to is named at the top of the window, beside the
  grouping and the sort, and can be cleared from either end. It lasts
  while you are looking and is not saved.

- **Side-by-side scrolls smoothly through a review of many small files.**
  A pull request of more than sixty-four files threw away everything it
  had worked out, over and over, and redrew the whole window on every
  frame of a scroll.

- **Closing a review, or quitting, asks about remarks written but not
  added**, and keeps them as unsent remarks if that is what you want.
- **Several remarks can be half-written at once**, each on its own line,
  and they survive turning to another file: a box stays where it was
  opened, with what you typed still in it, and is there again when you
  come back.

## 2.5.0

- **Remarks can be formatted without typing markdown.** Buttons above the
  box for bold, italic, code, links, quotes and lists, with ⌘B, ⌘I,
  ⌘E and ⌘K, and a preview of what will be sent.
- **Backticks and accents can be typed in a remark again.** A key that
  waits for the next one — which on a German keyboard is how a backtick
  is typed — was being dropped before it became a character.
- **Large diffs open and scroll faster**, with files of a few thousand
  lines no longer juddering.
- **A diff of many files scrolls without stalling.** What each file needs
  is worked out while you read the first one, starting with the file you
  opened.
- **A pull request that has been pushed to is fetched again**, so the
  diff shows the same commit as the list of commits beside it.
- **An open diff says when the pull request has moved on**, with a button
  to fetch it again.

## 2.4.0

- **The token's description in Settings lists everything the app writes**
  with it: remarks and replies, reviews, resolving conversations, labels,
  viewed ticks and merges.

- **Reviews open in their own window**, with the code running to the
  edges.
- **Several reviews at once, as tabs.** A tab shows a dot while it holds
  remarks you have not sent.
- **The pull request's details beside the diff**, on ⌥⌘I: description,
  conversation, commits, checks, reviewers and the merge button. The edge
  can be dragged, and the width is remembered.
- **The code around a hunk, fetched from GitHub.** A row between the
  hunks says how many lines are hidden and brings them in on a press. The
  file header has a button for the whole file.
- **Conventional comment labels above the writing box** — *issue*,
  *suggestion*, *praise* and nine more, with *blocking*, *non-blocking*
  and *if-minor*.
- **A shut conversation shows its opening remark** beside the count.
- **The file tree marks the files that hold remarks**, and your own
  unsent remarks in purple.
- **Badges in comments are drawn as badges.**
- **Files with Windows line endings keep the usual line height.**
- **The tab bar leaves the list's title visible.**

## 2.3.1

- **A pull request's conversation**, under the description: the remarks
  that are not about a line of the diff.
- **Long remarks wrap** to the width of the column.
- **Settling a conversation folds it at once.**
- **Typing `@` offers an opaque list of names.**
- **The caret is in the box when it opens.**
- **Escape closes the box you are typing in.**
- **Prose inside a comment stays prose**, with no syntax colouring.
- **A diff with conversations on it scrolls smoothly.**
- **The diff's header fits on one line** at any window width.
- **The folded line is blue**, apart from the grey of code comments.

## 2.3.0

- **A pull request's commits, newest first**, each with its own checks.
  Fetched on the first click.
- **An issue's type and milestone are shown as what they are**; only the
  labels open the label picker.
- **Taking a label off shows on screen at once.**

## 2.2.0

- **Open the list you are looking at on github.com**, from a button in
  the bottom bar, with the filters and ordering carried across.
- **⌘R reloads the page you are looking at.** Reported by @marcreichel in
  #1.

## 2.1.0

- **The box you write a remark in has a border and a background**, with
  *Add* and *Cancel* under its left edge.
- **The names an `@` offers float at the caret**, driven by ↑ ↓ to
  choose, ⏎ to insert and esc to dismiss.
- **A conversation takes about a line of code less room.**
- **Settled conversations stand in the diff, shut**, and open on a click.

## 2.0.0

- **Write remarks on the lines of a diff and send them as one review.**
  The line number turns into a plus; what you write is kept on disk until
  you send it. Approve, ask for changes, or send the remarks without a
  verdict. If somebody has pushed since you wrote them, sending is
  refused.
- **Reply to a conversation, and settle it**, in either layout.
- **Merge a pull request from the pane**, by whichever method the
  repository allows. It says what is in the way, asks before it acts, and
  merges the commit it showed you.
- **Read a diff one file at a time** — ‹ 3 of 6 ›, or ⌥← and ⌥→.
- **Typing `@` in a comment offers the people it can reach**, with the
  login and the real name beside it.
- **Set and clear labels from the pane**, on issues and pull requests
  both. The ones already carried come first in the picker.
- **A pull request shows the labels it carries.**
- **Pictures in a body are drawn**, screenshots and badges both, with the
  full size one click away.
- **A conversation about code that has since changed stands where it was
  written**, with the few lines it was about.
- **Settled conversations are out of the way until you ask for them**,
  counted in each file's header.

## 1.8.1

- **The list column is drawn where it stands**, at every window size.
- **The detail pane can be widened without moving the sidebar.**

## 1.8.0

- **Settings has a Requests tab** — every call to GitHub, what came back,
  how long it took and what the hourly allowance had left, with a button
  that copies the lot.
- **The first rows appear as soon as they land.**
- **A momentary gateway error is asked again before it is believed.**
- **The detail pane can be dragged as wide as there is room for.**
- **The files in the pull request pane are in the order the diff reads
  them in.**
- **⌘Q puts the window away and leaves the app running**; quitting is
  ⌘⌥Q.

## 1.7.0

- **Everything the app draws clears 4.5 to one** against the ground it
  appears on, in both themes, with a test that keeps it there.
- **The detail pane counts the remarks on the diff.**
- **A mention leads the pane it arrives in**, under its own heading.
- **The mentions list says what was said.**
- **A file in the detail pane looks like something to press**, and a
  *Review* button opens the diff without picking a file first.
- **A pull request template's notes to the author are hidden**, as GitHub
  hides them.

## 1.6.1

- **The conversation count beside a file matches what the diff shows**,
  and every conversation the list counts is drawn somewhere.
- **A linked number is visible on the row you have selected.**

## 1.6.0

- **Opening a comment in the diff leaves the page where it is.**
- **The diff can be scrolled within a file**, fills the window, and a
  large one scrolls at a quarter of the cost.
- **A linked pull request's number says how it is going** — green for
  open, purple for merged, grey for closed.
- **Twelve more languages are highlighted**, variables and calls are
  marked as what they are, JSON reads as names and values, and PHP
  attributes are read as attributes.
- **An issue's number is always visible, and one click copies it.**
- **The panel of linked issues can be resized, and stays that size.**
- **Signing out stops everything still in the air.**
- **The pane's reload button fetches the ticks and review comments
  again**, which is also the answer to a force-push.
- **A list cut short says so.**
- **Checks that share a name are told apart.**
- **An approval you have just made stays on the row.**
- **A refresh asked for after a settings change is sent.**
- **A review request with an unreadable timestamp keeps its age.**
- **`---` in a diff is read as a line of code.**

## 1.5.0

- **Long lines wrap**, in both layouts, and the two columns stay level.
- **Side by side splits the width down the middle**, so every file opens
  looking the same.
- **The file list beside the diff can be dragged wider**, stays where it
  was put, and indents by four points a level.
- **Types have a colour of their own**, and far more words are painted.
- **A file that only adds or only removes lines is drawn across the whole
  width.**
- **The `+` and `−` markers sit in a column of their own.**

## 1.4.0

- **Each conversation sits under the line it was written about**, in
  either layout, with who said it and when. Settled ones arrive folded.
- **The file list says how many conversations each file still has open.**
- **Side by side** — the old file beside the new one, with a removal and
  the addition answering it on the same row where the two are
  recognisably the same line.
- **The words that changed are marked**, word by word.
- **Code spans in a rendered body have a band behind them.**
- **Files in the diff are listed by path.**

## 1.3.0

- **The diff carries line numbers**, each line's place in both files, and
  they can be switched off.
- **Ticking off a file leaves the next one's first line at the top of the
  column.**
- **A refresh GitHub does not answer leaves the last counts in the menu
  bar.**

## 1.2.0

- **The diff's text size can be chosen**, with ⌘+ and ⌘− while a diff is
  open.
- **The file's name stays at the top of the column** while you read its
  patch.
- **This changelog, and the window that shows it**, under *GitHub Monitor
  → What's New*.
- **A list item wrapped over several lines is one item.**

## 1.1.0

- **Viewed files, synchronised with GitHub** — ticking a file here ticks
  it there, a ticked file folds away, and GitHub's *dismissed* stays
  unfolded.
- **Every file's patch opens in one scrolling overlay with a file tree to
  jump by.**
- **Patches are syntax-highlighted.**
- **Linked issues and pull requests**, told apart as *closes* and
  *mentioned*, in one panel reachable from the lists, both detail panes
  and the diff.
- **Approving from the diff is bound to the commit you read**; if
  somebody pushed since, it is refused.
- **A pull request's description renders as Markdown**, folded away by
  default, and the row says whether it still merges into its base branch.
- **Relative dates in a search** — `closed:>@today-1w` and the like.
- **One list GitHub refuses leaves the others refreshing.**
- **Sorting, grouping and draft visibility are remembered per list**, and
  lists can be written to a file and read back.

## 0.1.0

The first signed and notarised build: lists you define, unread mentions,
the menu bar counts, the detail pane, and the workload and trend charts.
