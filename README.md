# GitHub Monitor

A macOS menu bar app that shows how much GitHub work is waiting for you — and
lets you do most of the reviewing without leaving it.

The counts live in the menu bar. A popover gives a short overview; a separate
window gives the full lists, the diffs, the charts and the settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/tour.gif">
  <img alt="A tour: the lists and a row's detail pane, a review in its own window, a name looked up from the diff, the full review's progress, the conversation, a remark being written, and the charts" src="Docs/screenshots/light/tour.gif">
</picture>

The project page is at <https://sidler.github.io/GitHubMonitor/>.

## In short

**Review without leaving it**

- Every file's patch in a review window of its own — one column or two, all files or one at a time
- A full review by Claude Code before yours: it reads the pull request with the whole repository open and proposes remarks, none of them sent
- Write remarks on lines, gather them into one review, send it when you are done
- Answer conversations and settle them; `@` offers the people the mention will actually reach
- Approve, request changes, or merge — each bound to the commit you read, refused if somebody pushed since
- One page holding everything said about it: the reviews, the plain comments, every conversation on the diff, and the remarks you have not sent
- After a push, read only what is new since your last review; what you had not sent yet comes along
- Jump from a name to where it is declared and used, step from change to change, and go back again
- Read a pull request commit by commit, without indentation changes, generated files or moved code in the way
- See what the checks say at the line they say it about
- See why a check failed and run it again, turn auto-merge on, update the branch, switch between draft and ready
- Set and clear labels, read a pull request's commits, see the pictures in a description

**Know what is waiting**

- Lists you define, in GitHub's own search syntax, as pull requests or issues
- Rows that answer at a glance: checks, review state, whether it still merges, how long it has waited on *you*
- Unread mentions, from the notifications API, answered from the pane they are read in
- Notifications for the lists you choose, and rows you can put off until tomorrow, next week or the next push
- Where a ticket stands: who it is on, the boards it sits on, and the column it is in on each
- Charts: who is carrying what, how a repository moves over time, and how you yourself review

**Stay out of the way**

- Counts in the menu bar; the window only when you want it
- What GitHub charged for the last refresh, in plain sight, and polling that stops before the allowance does
- No account anywhere but GitHub: the token lives in the keychain, and the app talks to GitHub alone — a full review runs your own Claude Code, under your own sign-in

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/window.png">
  <img alt="The window: a list, a row's detail pane, and what it links to" src="Docs/screenshots/light/window.png">
</picture>

## What it does

**Lists you define.** Each is a title and one or more GitHub searches, shown as
pull requests or as issues. It starts with reviews requested of you or your
teams, the pull requests you opened, and the issues assigned to you — all three
editable like any other, and all of them exportable to a file and importable
again. A list's search is GitHub's own syntax, one search per line, results
merged. `@me` is you, and GitHub resolves team membership itself. Lists page to
300 rows and say how many more the search found.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/menubar.png">
  <img alt="The menu bar item and the panel under it" src="Docs/screenshots/light/menubar.png">
</picture>

**Unread mentions.** Unread notification threads matching the reasons you care
about. Not a search, so not a list: they come from the notifications API, which
has an hourly allowance of its own.

**Notifications, where you ask for them.** Off to begin with, and switched on
per list under *Settings → Lists*: a new review request, a mention, and — on
your own pull requests — a review or a failed check. A click opens what it is
about.

**Not now.** Right-click a pull request to put it off until tomorrow, next week
or the next push. It leaves the list and its count and comes back by itself; a
line under the list says how many are put off and brings any of them back. This
is kept on your Mac: nobody on GitHub is told.

**Any pull request, by its link.** ⌘O takes a link, `owner/repository#12`, or
the number alone where a repository is on screen, and opens the review whether
or not a list holds it. From outside the app,
`githubmonitor://open?url=<link>` does the same — for a bookmarklet, a script or
a launcher.

**Rows that answer at a glance.** Review decision, check results, whether the
pull request still merges into its base branch, how far the review has got, and
how long it has been waiting on *you* — the date turns orange and then red once
your own review has been outstanding too long. Every symbol has a tooltip,
which appears after 300 ms rather than the system's second and a half.

**Sorting and grouping per list.** Last updated, date opened, type, or waiting
longest; flat, by repository, by type, or — for issues — by board. Drafts shown
or hidden. Each list remembers its own choices. A box over the list narrows it
to the rows whose title holds what you type.

**A detail pane** for the selected row: branch and merge state, the change
counts, the description rendered as Markdown — folded away by default, so the
rest is not pushed off the pane — every changed file, every check with its
result, each reviewer with where they stand, and what is still missing for a
merge. Markdown includes tables,
task lists, code fences with syntax highlighting, and quotes.

**The diff, in a window of its own.** A double-click on a row — or the button
on it — opens every file's patch in a review window with a file tree to jump
by, because a diff read three words at a time in a 400-point pane is not read.
Files are listed by path, so the column and the tree beside it move together.
Line numbers down the side give each line's place in both files. Command-click
several rows to open a window for each: the file lists are asked for together,
so a handful opens about a third quicker. Type part of a path to narrow the
tree (⌥⌘F), or hide the files you have already ticked as viewed. The tree reads
folders first, then files, each alphabetically, and the diff and the pager
follow the same order.

**Search the whole diff.** ⌘F looks for text in every file of the review at
once — the lines of the patch, the conversations on them and your own unsent
remarks — and steps through the matches with Return or ⌘G. The tree shows only
the files with matches and how many each holds; a file ticked as viewed opens
for a match and keeps its tick.

**Every file, not only the changed ones.** The folder button over the tree
switches it to the whole commit the review is of: every file, the changed ones
standing out among the rest. Pick one the pull request did not touch and it
opens whole in place of the diff, read only; ⌘F then searches every file of
the commit at once. It reads the app's own clone, so a pull request that has
had a full review is there at once, and any other is one *Load Repository*
away.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/review.png">
  <img alt="A review in its own window: the file tree, the patch, and the pull request's details beside it" src="Docs/screenshots/light/review.png">
</picture>

**All the files, or one at a time.** A long scroll is right for a small
review and wrong for forty-three files, where the file you were reading is
easier to scroll past than to find again. A pager in the diff's header — or ⌥←
and ⌥→ — moves a file at a time, and the tree beside it still jumps anywhere.

**Through a review by keyboard.** ⌃⌘↓ and ⌃⌘↑ go to the next and the previous
open conversation, ⌃⌘→ to the next file not yet ticked, and ⌃⌘V ticks the one
being read and moves on. All four are in the *View* menu.

⌥↓ and ⌥↑ step from change to change, and ⌘[ goes back to where the last jump
started. ⇧⌘O opens a file by a few letters of its name.

**What is behind a line.** ⌘-click a name, or press ⌃⌘J, for where it is
declared and used in every file of the commit. It goes by the look of a line
rather than by a compiler, so two methods of one name are two answers. ⌃⌘B says
who last changed the line under the pointer and with which pull request, ⌥⌘B
says so beside every line.
Both ask git in the app's own clone rather than GitHub's API, so the first time
in a repository waits for the clone. ⌃⌘E opens it in your editor, in a copy of the pull request the app keeps at
its commit until it is closed. A copy you have changed something in is neither
moved nor removed. Under *Settings → General* you choose the editor and, if you
would rather land in your own checkouts, the folder they are in.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/usages.png">
  <img alt="A name looked up from the diff: where it is declared and every line that uses it, under the patch" src="Docs/screenshots/light/usages.png">
</picture>

**Less in the way.** The bar over the diff narrows it to one commit or to
several, and hides changes that are only indentation, except in languages where
indentation means something. Files a tool wrote start folded, and code that
only moved is drawn fainter with a note of where from. Remarks go on the newest
commit, so an older one is read only.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/blame.png">
  <img alt="Who wrote each line beside the patch, and a method drawn fainter with a note of the file it moved from" src="Docs/screenshots/light/blame.png">
</picture>

**Only what is new.** When somebody has pushed since your last review, a line
over the diff offers just those changes, within the files of the pull request.
Remarks can be written there on any line the whole diff has too. After a rebase
or an amended commit there is no telling what is new, and it says so and shows
everything.

**Unified or side by side.** One column is what a patch is and fits anywhere;
two columns put the old file beside the new one, which is what you want when a
line was edited rather than replaced. Switched from the diff's own header,
from *View*, or in Settings. Lines too long for their column wrap rather
than scrolling sideways. Side by side lines up a removal with the addition
that answers it only where the two are recognisably the same line — the rest
get a row each, rather than being paired by position with whatever was left
over.

**The words that changed are marked.** On a line that was edited rather than
replaced, the parts that actually differ are drawn bold and on a stronger
band, in either layout. A change in indentation alone is marked too.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/side-by-side.png">
  <img alt="The same patch in two columns, with the changed words marked" src="Docs/screenshots/light/side-by-side.png">
</picture>

**Approving, from the diff.** The approval is bound to the commit whose diff was
on screen: if somebody pushed since you started reading, it is refused rather
than applied to code you did not see. It asks first, says whether auto-merge is
armed, and the list and pane carry the approval straight away. "Request
changes" sends what you have written and asks for changes; with nothing
written, it opens the pull request on GitHub instead.

**A full review before yours.** *Full review* checks the pull request out at
its own commit, in a clone the app keeps for itself, and has Claude Code read
it with the whole repository open — the callers of what changed, the tests, the
project's own `CLAUDE.md`. First it reads the ticket the pull request resolves
— the issue its title opens with, or the one it closes — and checks the change
against it: a requirement missed or half done comes back as a remark or a note,
and the run says when there was no ticket to check. It can read, never run or change: it is given the
tools that read and no others, so nothing in the pull request is executed on
your machine. Your own checkouts are never touched. What it finds comes back as
your own unsent drafts: remarks on the diff's lines under a conventional word,
a summary for what the review says as a whole, and notes on code outside the
diff, which go to the conversation. Every one of them is edited or deleted
before anything leaves the app. While it runs, its button says which step it is
on and which file it is reading, and it carries on if you close the diff. What
it is asked for is a text box in Settings: what to look for, how much to say,
and which language to say it in. Press *Analyse* there and it learns your own
voice from your last 150 reviews that say something — your tone, what you look
for, a few of your sentences — so its remarks read like yours. The profile is
text you can read and change, and the brief wins where the two disagree. It is
also told what has been said already — the conversations, open and settled, and
your own unsent remarks — so it does not repeat them, and says which open points
the code now answers. A repository can have a brief of its own, added to the
general one.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/fullreview.png">
  <img alt="Settings on the Full review tab: the folder the clones are kept in, and the brief Claude Code is given" src="Docs/screenshots/light/fullreview.png">
</picture>

**Remarks on the lines, gathered into one review.** The number in the gutter
turns into a plus as the pointer passes it; what you write is kept until you
send the review, so the author is told once rather than five times. Drag the
plus down the gutter, or shift-click the last line, and the remark covers a
block; *Suggest* then takes those lines into a suggestion the author can commit
with one press. Replies to
a conversation go the same way. Everything unsent survives quitting the app,
and is bound to the commit it was written against. If somebody pushes while a
review is half written, reloading brings the remarks along to the same lines
where those are still there; the ones whose lines are gone are listed, to keep
as a note or delete, and never quietly attached to other code.

**Conversations where they were written.** Each one stands at its line, settled
ones shut, with the few lines of code it was about where GitHub no longer gives
it a place. Answer or settle from the thread itself; settling happens at once,
an answer waits for the review.

**Everything said about it, on one page.** The first entry in a review's tree
is not a file: it is the conversation. What was said with a review, what was
said on its own, and every conversation on the diff — grouped by file, with the
line each belongs to, a press away from that line. Your own unsent remarks are
listed under *Not sent yet*, so nothing is left behind in a file you turned
away from. A remark about the whole pull request can carry a conventional word
too.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/conversation.png">
  <img alt="The conversation page: what was said with a review, what was said on its own, the conversations on the diff, and one remark not sent yet" src="Docs/screenshots/light/conversation.png">
</picture>

**`@` offers the people it would reach.** Not the members of the repository and
not whoever has touched it, but GitHub's own answer to who a mention there
actually notifies. The list appears at the caret and is driven by the keyboard:
↑ and ↓ choose, ⏎ inserts, escape puts it away.

**Asking somebody, and asking again.** A filtered list of who the repository
can be asked, from either sidebar. A review that was dismissed can be asked for
again with the ↻ beside the reviewer's name, without opening a browser.

**Merging.** From the pane, bound to the commit that was read, with the ways
that repository allows and no others. What stands in the way is said rather
than greyed out: a conflict, checks that have not passed, a review that was
asked for and is missing. The menu beside it turns auto-merge on and off,
updates the branch from its base, and switches between draft and ready — each
offered only where GitHub says you may.

**What a merge still needs** stands in the pane one by one: the code owner whose
review is missing and for which files, how many approvals are short, the
required checks that failed, are running or have not reported, conversations
that have to be resolved. Read from the branch's protection and its rulesets;
what could not be read is said as well. Reviewers who are code owners of a
changed file are marked as such.

**Checks that failed.** Each opens its log on GitHub and unfolds to what it
reported, file and line where it named them. The failed jobs of GitHub Actions
can be run again from the pane.

**Answering, assigning, closing.** Issues, pull requests and mentions have a
comment box in their pane; it sends at once, and keeps what you have not sent.
Your own comments can be changed after the fact. An issue can be given to
somebody, closed as completed or not planned, and opened again.

**Labels.** The ones an item carries are shown and can be set and cleared from
the pane, against the repository's own list, searchable where it runs to
hundreds. The ones already on it come first.

**Pictures in a description** are drawn rather than linked, including the
private attachments GitHub serves only to somebody signed in. A small picture
stays small; a click opens it full size without leaving the app.

**A pull request's commits**, newest first, with each one's own checks — so the
list says not only what was done but when it went green. Read only when you
open the section; the count beside the other numbers costs nothing.

**Linked issues and pull requests.** What GitHub itself links, plus numbers
written at the head of a title or in a description. A panel — the same one from
the list, from both detail panes and from the diff — summarises the other side
without leaving what you were reading.

**Where a ticket stands.** An issue's pane says what state it is in, who it is
on, and the boards it sits on with the column it is in on each. The column can
be changed from the pane — press it and pick — and a list of issues can be
grouped by board beside *By repository*. A linked ticket names its board and
column too, so a pull request says where the work it answers has got to.

**Charts.** *Workload* is one repository's open pull requests per author, ready
and draft as separate segments. *Trends* follows a repository over time. *My
Trends* is about you: how long reviews wait on you, how fast you answer, and
who you review with.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/screenshots/dark/trends.png">
  <img alt="My Trends: what you opened, when, and who comments on it" src="Docs/screenshots/light/trends.png">
</picture>

**A sidebar that follows your lists.** Every list switched on for the window
appears in it, each with the repositories its rows actually came from
underneath — one click narrows the view to that repository's share of that
list. A list covering a single repository can have that row hidden, since it
would only repeat a count that already covers everything.

**The hourly budget, in plain sight.** Settings report what GitHub actually
charged for the last refresh and what that comes to over an hour, read from
GitHub's own figure rather than estimated. Refreshing stops on its own when the
allowance runs low and picks up again when it is restored.

## Install

```bash
brew tap sidler/tap
brew trust --cask sidler/tap/githubmonitor
brew install --cask githubmonitor
```

Homebrew asks you to trust a tap that is not its own before it will run
anything from it — the middle line is that consent, and it is needed once.

Or take the zip from [the latest
release](https://github.com/sidler/GitHubMonitor/releases/latest), unpack it
and move `GitHubMonitor.app` to `/Applications`.

Either way the app is signed with a Developer ID and notarised by Apple, with
the ticket stapled to the bundle, so it opens without a Gatekeeper warning and
without needing the network the first time:

```
$ spctl --assess --type execute /Applications/GitHubMonitor.app
/Applications/GitHubMonitor.app: accepted
source=Notarized Developer ID
```

The app has no Dock icon; look for its icon in the menu bar.

When a newer release is out, the popover says so, with the release page and the
Homebrew command to copy. It installs nothing itself. Homebrew can be a little
behind the release: if `brew upgrade` finds nothing yet, try again later.

## Requirements

- macOS 26 or later — the app uses the system's own glass materials rather than
  reproducing them
- A classic GitHub personal access token — see [Setting up the
  token](#setting-up-the-token)

To build it yourself you also need a Swift 6 toolchain. Xcode is not required;
the Command Line Tools are enough.

## Build and run

```bash
make run
```

This compiles the package, assembles `.build/GitHubMonitor.app`, ad-hoc signs it
and launches it. Other targets:

| Target | Purpose |
|---|---|
| `make build` | Compile only |
| `make bundle` | Compile and assemble the signed `.app` |
| `make install` | Copy the app to `/Applications` and launch it |
| `make uninstall` | Remove it from `/Applications` |
| `make icon` | Regenerate `AppIcon.icns` from `Resources/AppIcon.svg` |
| `make test` | Run the unit tests |
| `make clean` | Remove build artifacts |

Install before enabling *launch at login*: the login item records the app's
path, so an app running from `.build/` loses its entry on the next clean. If
the setting was already on, switch it off and on again after installing.

The app has no Dock icon; look for its icon in the menu bar. `make run` kills a
previously running instance first.

To open a specific surface straight away — useful for screenshots, since the
app otherwise only reacts to a click on the status item — pass `--open` with
`popover`, `mentions`, `dashboard`, `trends`, `myTrends`, `settings` or a
list's id. `--sample` fills the app with made-up data so the whole interface
can be exercised without a token.

```bash
open -n /Applications/GitHubMonitor.app --args --open settings --sample
```

`settings:general` opens a particular settings tab. `--big` fills the sample
pull request with a review of forty-three files and a couple of thousand
changed lines, which is where the diff's scrolling is worth looking at.
`--fail` marks the last
refresh as failed on top of the sample data, which is how to see what the menu
bar does when GitHub does not answer. `--theme dark` or `--theme light` draws
the app in one of them whatever the Mac is set to, which is how to look at
both without changing a system-wide preference — worth doing for anything to
do with colour, since a contrast that holds in one theme can fail in the
other. The same switches are read from the
environment as `GHM_OPEN`, `GHM_SAMPLE`, `GHM_BIG`, `GHM_FAIL` and
`GHM_THEME`, which is what to use
when launching the binary directly rather than through `open`.

### Signing

Run this once before the first build:

```bash
./Scripts/create-signing-certificate.sh
```

It creates a self-signed code signing certificate in your keychain, and the
Makefile picks it up automatically.

If the script fails on the keychain import, use Apple's own route instead —
it does not go through PKCS#12 and is the more reliable of the two:

1. Open **Keychain Access**
2. Menu: *Keychain Access → Certificate Assistant → Create a Certificate…*
3. Name `GitHub Monitor Dev`, Identity Type *Self Signed Root*,
   Certificate Type **Code Signing**
4. Tick "Let me override defaults" and accept every following screen
5. Run `make bundle` — it finds the certificate on its own

Either way, `make bundle` prints which identity it used.

Without it the build falls back to an ad-hoc signature, which is *not* an
identity: Little Snitch reports "the process has no code signature" and asks
again after every build, and the Keychain treats each build as a different
application, so the stored token needs re-authorising every time. With the
certificate, both ask once and then remember.

### Releasing a signed, notarised build

`make release` builds, signs with a Developer ID, submits the result to
Apple, staples the ticket and then checks what another Mac will conclude.
Two things have to be arranged once before it works, and neither can be done
from the command line:

1. **A "Developer ID Application" certificate.** From the paid Apple
   Developer Program: create a certificate request in Keychain Access
   (*Certificate Assistant → Request a Certificate From a Certificate
   Authority*), upload it at developer.apple.com under *Certificates*,
   download the `.cer` and double-click it. The other certificate types do
   not work — "Apple Development" is for testing, "Apple Distribution" is
   for the App Store.
2. **Notarisation credentials**, stored once under a profile name:

   ```bash
   xcrun notarytool store-credentials "GitHubMonitor" \
     --apple-id you@example.com --team-id YOURTEAMID \
     --password <an app-specific password>
   ```

   The password is an app-specific one from appleid.apple.com, not your
   Apple ID password.

Signing alone is not enough: since macOS 10.15 an app that is signed but not
notarised is refused with "Apple cannot check it for malicious software".
Notarising without stapling leaves it needing the network on first launch.
The target does all three and then asks `spctl` — Gatekeeper's own verdict —
whether it would let the result run.

Publishing a release is three more steps: tag it, attach
`.build/release-app/GitHubMonitor-<version>.zip` to a GitHub release, and
update `version` and `sha256` in the cask at
[sidler/homebrew-tap](https://github.com/sidler/homebrew-tap). Take the
checksum from the file GitHub serves rather than the local one — they should
match, and it costs one `curl` to know rather than assume.

`CFBundleVersion` is not edited by hand. `Scripts/assemble-bundle.sh` writes
the number of commits into the bundle at build time, so it rises on its own
for anything that compares builds. It does mean the release has to be built
after the version commit, or the number belongs to the previous state.

The whole sequence is written down as a skill, in
[`.claude/skills/release`](.claude/skills/release/SKILL.md). It shows the
changelog for approval first, and publishes nothing without it.

### Network access

The app talks to `api.github.com` and `avatars.githubusercontent.com`, and a
full review, a file opened in your editor and who wrote a line clone and fetch
from `github.com`. If you run a firewall such as
Little Snitch, allow those hosts for GitHubMonitor. Once a day it asks
`api.github.com` for the latest release of the app itself, without your token;
*Settings → General* switches that off. A full review and the voice
analysis start Claude Code, which makes its own connections to Anthropic under
your own account.

## Setting up the token

The app needs a **classic** personal access token. Fine-grained tokens do not
reliably cover the notifications API.

1. Open <https://github.com/settings/tokens> → *Generate new token (classic)*
2. Give it a name such as `GitHub Monitor` and an expiry you are comfortable with
3. Tick these scopes:
   - `repo` — read pull requests and issues, including private ones, and write
     what you ask for: reviews, comments, labels, assignees, merges
   - `notifications` — read notification threads and mark them read
   - `project` *(optional)* — name the boards a ticket sits on and move it to
     another column; `read:project` is enough to only read them
   - `read:org` *(optional)* — name the column a ticket is in on those boards,
     mark the files your teams own, and see who is in a team that CODEOWNERS
     names
4. Copy the token and paste it into the app under *Settings → Account*

> **Note on `repo`:** this scope grants read **and write** access to all your
> repositories. The app writes only when you press something that says so —
> sending a review, writing a comment, closing an issue, merging — but the
> token itself can do more than that. This is a GitHub limitation of classic
> tokens: there is no read-only variant that still covers private repositories.

When the token expires, the menu bar icon switches to a warning symbol and the
popover tells you what to do.

## Configuration

Settings are split into six tabs.

**Account** — the token. It says what each scope buys and which of them the
token is missing.

**Lists** — the lists themselves: title, symbol, searches, what they show, and
where each appears (window, popover, menu bar), and whether it sends
notifications. Drag to reorder; the sidebar,
the popover and the menu bar all follow that order. Lists can be written to a
file and read back, with a confirmation naming what an import would replace.

**Filters**

| Setting | Effect |
|---|---|
| Repositories | Restrict counting to given owners or `owner/repo` entries. "Add from current results" offers what is actually in your lists. |
| Mention reasons | Which notification reasons count towards the badge. With none selected the count stays at zero. |

**General**

| Setting | Effect |
|---|---|
| Menu bar display | All counts / single total / hide zeros |
| Waiting reviews | After how many days a waiting review is marked, and when it is called overdue |
| Sidebar | Whether to hide the repository row when a list covers only one |
| Refresh interval | How often to poll, with what the last refresh cost |
| GitHub's hourly budget | What is left of each allowance, and when it resets |
| Check for updates | Ask GitHub once a day for the latest release of this app, and mention a newer one in the popover. On unless switched off. *Check Now* asks at once and says what came of it. |
| Launch at login | Register the app as a login item. The entry points at the app's current location, so moving it afterwards breaks it. |

**Full review**

| Setting | Effect |
|---|---|
| Where the clones live | The folder the app clones each repository into, once, and checks every pull request out of at its own commit. Empty means `~/Library/Application Support/GitHubMonitor/Repos`. Who wrote each line of a diff is read from the same clone. Cloning and fetching use the app's own token. |
| The brief | What Claude Code is asked for: what to look for, how much to say, which language. Empty means the default. |
| Per repository | What to add to the brief in one repository. |
| Your voice | How you review, learned from your last 150 reviews that say something, across every repository: tone, focus, a few of your own sentences. Added after the brief, which wins where they disagree. *Analyse* sends those reviews to Claude Code in full, private repositories and code included; it runs only when you press it. Empty means the brief alone is used. |

**Requests**

Every request to GitHub and what came back: when, which call, the status,
how long it took, what the hourly allowance had left, and — where something
went wrong — what GitHub actually said. The successes are there as well,
because a log holding only the failures cannot say whether anything was
working in between, which is the first question about an intermittent one.
Copy puts the whole thing on the clipboard as text.

The last few hundred, in memory only. Nothing is written to disk: this
answers what is happening now, and a file outliving that question would
carry your repository names around for nobody's benefit.

While the main window is open the app behaves as an ordinary application: it
appears in the Dock and the app switcher and shows a menu bar with the usual
shortcuts (Cmd+, for settings, Cmd+R to refresh, Cmd+W to close, and
Cmd+Option+arrows to move the detail pane down the list). Closing the window
returns it to a menu bar agent with no Dock icon.

Cmd+Q closes the window too, rather than ending the app. This one lives in
the menu bar, where its job is to keep watching after you have finished
looking, and Cmd+Q is the keystroke most people press to clear a window off
the screen. Quitting is Cmd+Option+Q, and the Quit button in the menu bar's
own popover.

## The sample content

`--sample` fills the app with made-up repositories and people so the whole
interface can be exercised without a token. It is also where the screenshots
above come from, which is why none of them show real work. The fixtures live in
`Sources/GitHubMonitorKit/Model/SampleData.swift`, and the tests draw on the
same ones, so a row in a test looks like a row in the app.

## Changelog

[CHANGELOG.md](CHANGELOG.md) — the app ships it and shows it under *GitHub
Monitor → What's New*, so it reads the same file rather than a second copy
that would go stale.

## Licence

MIT — see [LICENSE](LICENSE).

## Project layout

```
Sources/GitHubMonitorKit/   All logic and UI (unit testable)
  Model/                    Data models, settings, status bar title logic
  App/                      AppKit shell: status item, windows
  UI/                       SwiftUI views
Sources/GitHubMonitor/      Thin executable bootstrap
Tests/                      Unit tests for the non-UI logic
```
