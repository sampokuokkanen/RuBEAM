---
name: rubeam-review
description: Review the current branch of RuBEAM with one fresh subagent before its pull request is opened. Use before every `gh pr create` in this repository, or when asked for /rubeam-review. Not for reviewing other people's pull requests.
---

# Review a branch before its pull request

One subagent that hasn't seen the work reviews the branch, mostly by running Ruby on CRuby and RuBEAM. You check
what it finds and fix what's real. Push, open a pull request or comment on GitHub only if the user asked for that.

## 1. Prepare

1. `git fetch origin main`. Stop if the branch is `main`, or `git status --short` shows changes that belong to the
   branch: commit those first.
2. Bring the branch up to date if `origin/main` has moved, and build (`mix escript.build`), but not while a test run
   uses this folder's `./rubeam`.
3. Look for what mustn't be published: `git diff origin/main...HEAD` holding a home or temporary path, a name, an
   e-mail address or a key; a file that was untracked on purpose.

A change to documents or comments only: check the claims against the code yourself, and skip the subagent.

## 2. Start one reviewer

A fresh general-purpose subagent, at medium effort. If you can't start one, say so; don't review your own work in its
place. Fill in the brackets, and don't add what you think of the change:

```text
Review a branch of RuBEAM, a compiler from Ruby to the BEAM, in <folder>: `git diff <base commit>...<head commit>`.
What it's for: <one or two sentences>.
Read AGENTS.md first, and the parts of docs/ on what the branch touches. docs/limits.md lists the differences from Ruby
that are known: they aren't findings.

Find where it's wrong. CRuby is right by definition, so for each changed behaviour write small Ruby files in a new
temporary directory and compare `ruby f.rb` with `RUBEAM_QUICK_COMPILE=1 <folder>/rubeam --compile f.rb`. Try what the
tests of the branch don't: nil and empty values, subclasses, blocks and keywords, frozen objects, exceptions and `ensure`,
a second call, a second thread. test/rails/run.sh shows the flags for a file that needs Rails.

Look for these first:
- A difference that's silent: another value, nil, or a change that's lost, where it should do as Ruby does or raise with
  a message that says what to do instead.
- A change in place to what's a copy here: a Hash or Array that a method returned, a constant, `self` in a block.
- State that belongs to one process (holders) used by another, or shared state changed without its lock.
- A compiler pass that goes by a name or a shape: what else has that name or shape, in Rails and in other gems?
- A patch in shims/patches that differs from the Rails or gem code it replaces: a branch, a return value, a method's
  visibility, a hook that a subclass overrides.
- Work for each request: `persistent_term.put`, a process's dictionary that grows, a call that was made once before.
- A test that would pass without the change, or depends on timing. A number or a claim in docs/, a comment or the README
  that the code doesn't bear out.

Don't edit the repository, build in it, commit, or write to GitHub. Don't run the full suites: they run elsewhere.
Skip style, and anything you can't show. If nothing is wrong, say that.

Return for each finding, the worst first: file:line, what's wrong, and the Ruby file with both outputs (or, if it can't be
run, the steps that lead to it). Mark what you didn't reproduce as unconfirmed. Then one line on what you tried that held.
```

## 3. Deal with what it finds

1. Reproduce each finding yourself. It can be wrong, or be the same on `origin/main`.
2. Fix those this branch causes, each with a test recorded from CRuby, or, where RuBEAM raises and CRuby doesn't, one
   that checks the error (`test/rubeam_test.exs`). A bug that `main` has too goes to the user as a finding of its own,
   unless the fix is small and in the code this branch changes.
3. What stays different by design goes in `docs/limits.md`.
4. Run the tests that AGENTS.md asks for before a commit. One review is enough, unless a fix rewrote a part of the change.

Tell the user, in a few lines: what was found and fixed, what was wrong and why, what's left for them to decide.
