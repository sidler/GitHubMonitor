---
name: release
description: "Cut a release of GitHub Monitor: version the bundle and the project page, move the changelog, sign and notarise with a Developer ID, publish the GitHub release and update the Homebrew cask. Use when asked to release, ship, publish or tag a version of this app, or to update the brew cask after one. Not for ordinary builds — `make bundle` and `make install` need none of this."
---

## What a release is here

Six things have to end up agreeing with each other, and a release is
finished only when all six do:

| | |
|---|---|
| `Resources/Info.plist` | `CFBundleShortVersionString` |
| `CHANGELOG.md` | a `## <version>` section, newest first |
| `index.html` | the version under the hero's buttons |
| the git tag | `v<version>` |
| the GitHub release | `GitHub Monitor <version>`, with the zip attached |
| the cask | `version` and `sha256` in `sidler/homebrew-tap` |

Anything less is a half-release somebody discovers later: a tag with no
download, or a cask pointing at a file that is not there.

**Nothing is published before the user has seen the changelog and approved
it.** Being asked to release is not that approval. See *The approval* below.

## Before starting

### See what is going out

```bash
git fetch origin --tags
git describe --tags --abbrev=0 origin/master
git log --first-parent --oneline "$(git describe --tags --abbrev=0 origin/master)"..origin/master
```

In a shallow clone, run `git fetch --unshallow` first, or the tag is not
found. Compare that list with the *Unreleased* section. A change users will notice
that has no entry needs one drafted; an entry whose change is not on master
has to go. Check too that the tests on master are green. If nothing has
landed since the last tag, say so and stop.

### Draft the changelog

Write the section as it would ship, and note which entries you cut,
shortened or added. The text ends up in the release notes, which can be
corrected afterwards, and in the app, which cannot: it ships `CHANGELOG.md`
inside its bundle, so once the zip is notarised, the text in that build's
*What's New* is final.

What the file is for, and what it is not:

- **One line per entry**, the benefit first, in bold. The mechanism, the
  reasoning and the measurements belong in the commit message.
- **No bugfixes.** The file says what is new, not what was repaired. If a
  release holds nothing else, ask the user what the section should say.
- **Short enough to skim**, because the window it is read in is skimmed.
  If an entry needs a second sentence to make sense, the first sentence
  is wrong.

### The approval

Stop here and show the user, in one message:

1. **The full text of the changelog section**, as it will ship. The text
   itself, not a summary of it and not only a link to the file.
2. What you cut, shortened or added against *Unreleased*, in a line each.
3. The version number. Ask for it if they did not say one. Do not pick it
   yourself: the difference between 1.1.1 and 1.2.0 is a judgement about
   the work, not about the diff.
4. What their yes sets off: merging the version commit, notarising,
   pushing the tag, publishing the GitHub release, pushing the cask.

Then wait. Do not merge, tag, notarise or publish anything until they have
answered; drafting the version commit on a branch meanwhile is fine.

Ask them to answer in their own words, in the conversation the release
runs in, and to name the steps. A bare "yes", or an approval passed on from
elsewhere, may be refused by the permission checks halfway through. Offer
the sentence to send, in their language:

> The changelog is fine. Merge the version commit, notarise <version>, push
> the tag, publish the GitHub release and push the cask.

**The approval covers that text and no other.** If the user asks for a
change, or an entry changes later for any reason, show the new section and
ask again. Silence, or an answer about something else, is not a yes.

### Three things that cannot be arranged from here

Building and publishing need the user's Mac. These must already be true
there:

1. A **Developer ID Application** certificate in the keychain
   (`security find-identity -v -p codesigning | grep "Developer ID"`).
2. Notarisation credentials stored under the profile `GitHubMonitor`.
   These are the user's Apple credentials: **never type them into a
   command.** If the profile is missing, stop and give the user the
   `xcrun notarytool store-credentials` line to run themselves.
3. **The machine unlocked, with the display awake.** Signing reaches into
   the keychain, and so does the commit signature. A sleeping display
   fails both with errors that name neither cause: `1Password: failed to
   fill whole buffer` on the commit, and a codesign that hangs. Wait for
   the user rather than reaching for `--no-gpg-sign`.

## The steps

### 1. Version the bundle and the page

Set `CFBundleShortVersionString` in `Resources/Info.plist`.

Leave `CFBundleVersion` alone. `Scripts/assemble-bundle.sh` overwrites it
at build time with `git rev-list --count HEAD`, so it rises on its own and
a hand-edited value is thrown away. It does mean **the build must be made
after the version commit**, or the number belongs to the previous state.

The project page names the version too, in the small print under the
hero's buttons near the top of `index.html`:

```html
<p class="fine">Version 2.20, for macOS 26 or later. Free, MIT licensed.</p>
```

It is written short — `2.20`, not `2.20.0` — so a patch release often
leaves it as it stands. Read it and decide; do not assume either way. The
page is served by GitHub Pages from the default branch's root, so the new
number is live as soon as the version commit reaches master and there is
nothing further to deploy. That is before the download exists, so go on to
the build straight after the merge. If the release then stalls, tell the user
that the page is ahead of it and offer to put the line back.

The section below it, `id="new"`, says what that release changes about a
review, and the link to it and its heading name the version as well. It
belongs to 2.20: rewrite it when a release has as much to say, and
otherwise leave it, version and all.

### 2. Move the changelog

Rename the `## Unreleased` heading to `## <version>`, keeping it above the
older versions. The section is the approved text, word for word. Add a new
empty *Unreleased* section only once there is something to put in it.

Two things depend on the shape of that file, both of which break quietly:

- `Changelog.newestVersion(in:)` returns the first `## ` heading **that
  begins with a digit**. A version heading that starts with anything else
  is skipped, and the "What's New" window falls back to its plain title.
- `ChangelogTests`, in `Tests/GitHubMonitorKitTests/ViewedFilesTests.swift`,
  names versions literally in two places: the first
  `#expect(text.contains("## …"))` and the expected newest version. The
  versions in `UpdateCheckTests.swift` are sample data and stay.
  **Update that test in the same commit** — it is the one test that has to
  be edited every release, and it is meant to be: it is what stops a
  release going out with a changelog nobody moved.

### 3. Test

```bash
make test
```

`swift test` on its own fails here — without a full Xcode the swift-testing
macro plugin sits where SwiftPM does not look, and `make test` passes the
plugin path. A failure that says `external macro implementation type ...
could not be found` is that, not a broken test.

### 4. Merge the version commit

Commit the version, the page, the changelog and the test together as
`Call it <version>`, on a branch, and open a pull request. Merge it once its
checks are green and the approval is there.

### 5. Check out what was merged

On the Mac, in a clean checkout that is not the user's working copy, with
the full history (the build number is a commit count):

```bash
git fetch origin
git checkout --detach origin/master
git status --short
git log -1 --oneline
```

HEAD must be the merge of the version commit. If something else has landed
on master since, check out that merge commit instead. The build and the tag
both belong to it.

This is the last moment the changelog can still change, so print the section
that is about to ship:

```bash
git show HEAD:CHANGELOG.md \
  | awk -v h="## <version>" '$0 == h {on=1; next} /^## / {on=0} on'
```

Compare it with the text the user approved. If it differs in any word, stop,
show it and ask again.

### 6. Sign and notarise

```bash
make release
```

This builds in release configuration, signs with the Developer ID under a
hardened runtime and a secure timestamp, submits the zip to Apple, waits,
staples the ticket and then asks Gatekeeper what another Mac would
conclude. It takes a few minutes, nearly all of it Apple's queue.

It leaves `.build/release-app/GitHubMonitor-<version>.zip`.

Read the output rather than the exit code: `notarytool` prints
`status: Accepted`, and `spctl` prints `source=Notarized Developer ID`.
If notarisation is rejected, `xcrun notarytool log <submission-id>
--keychain-profile GitHubMonitor` says why — usually a missing hardened
runtime or timestamp on something added to the bundle since. A
`connectTimeout` during the upload is the network, often a VPN or a
firewall between the Mac and Amazon S3: try again later, nothing is lost.

### 7. Tag it

Only now, so that a failed notarisation leaves no public tag without a
download. Push this one tag; `git push --tags` would send every local one.

```bash
git tag -a v<version> -m "GitHub Monitor <version>"
git push origin v<version>
```

### 8. Publish the GitHub release

The notes are the section printed in step 5, unchanged, plus the install
block:

```bash
gh release create v<version> \
  .build/release-app/GitHubMonitor-<version>.zip \
  --repo sidler/GitHubMonitor \
  --title "GitHub Monitor <version>" \
  --notes-file <notes>
```

End the notes with the install block and one line saying the build is
signed, notarised and stapled. Add nothing else: a release note that explains
a mechanism the changelog left out is a changelog nobody agreed to. Copy the
shape of the previous release (`gh release view --repo sidler/GitHubMonitor
--json body`, before publishing).

### 9. Update the cask

The tap is `sidler/homebrew-tap`, checked out locally at
`/opt/homebrew/Library/Taps/sidler/homebrew-tap`, which is an ordinary git
clone — commit and push there.

Take the checksum from **the file GitHub serves**, not the local zip:

```bash
curl -sL https://github.com/sidler/GitHubMonitor/releases/download/v<version>/GitHubMonitor-<version>.zip | shasum -a 256
```

They should match, and it costs one `curl` to know rather than assume — a
wrong `sha256` in a cask fails on the user's machine, not on yours.

Then set `version` and `sha256` in `Casks/githubmonitor.rb`, commit as
`githubmonitor <version>` and push.

### 10. Check what people will get

```bash
gh api repos/sidler/GitHubMonitor/releases/latest --jq '.tag_name, .assets[].name'
brew update && brew info --cask githubmonitor
```

Both must name the new version. The app's own update hint reads that latest
release, so a draft or a pre-release would never be announced. If `brew`
refuses the tap as untrusted, trusting it is the user's step, not yours.

This does not prove that the app installs. Look at `/Applications` before
trying: a development build from `make install` may be sitting there, and
replacing it is the user's decision. If you did not install it, report the
installation as untested.

If you install it to be sure, note that a cask-installed bundle in
`/Applications` is protected: a later `make install` fails with `Operation
not permitted`. Run `brew uninstall --cask githubmonitor` before going back
to development builds.

### 11. Update the README if the install story changed

The README's *Releasing a signed, notarised build* section is the prose
version of this skill. If a step here changes, it changes there too.

## Reporting back

Say plainly which of the six things above are done and which are not, and
give the release URL. If notarisation or the cask push did not happen, say
so — a release that is 80% done and described as done is worse than one
that is 80% done and described as 80% done.

Never filter the output of a step through `grep` and then treat "no
output" as success. That is how a failed install once looked like a
successful one for twenty minutes. If you filter, check that something
came back.
