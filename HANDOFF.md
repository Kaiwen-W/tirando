# Tirando handoff · 27 December 2026 (S9.12, S9.14 and S9.15 done, S9.13 under way)

## 1. Goal
M9, AI assistant. Only slice **S9.13 "Final check"** ([plan](plans/ai-assistant/plan.md) §6) is left: the four requests of plan §1 in the installed app on both songs, MuseScore, and the README's setup from a fresh clone.

## 2. Status
S9.12 is done and pushed. S9.13 is under way, without Ollama (the user's choice): everything that doesn't need the app window is done, see S9.13 in progress.md.

## 3. Done this session
- Committed: S9.1 `9723f42`, S9.2 `359befa`, S9.3 `bc968af`, S9.4 `e4fd573`, S9.5 `6c72970`, S9.6 `dc3e960`, S9.7 `71fe1dd`, key to the marks `5c2dfc9`, S9.8 `4d96e2e`, S9.9 `1f95d34`, S9.10 `abd748d`, S9.11 `a6483fe`. S9.12 `c5f7549`. All pushed.
- S9.12, engine files in `Packages/TabKit/Sources/TabKit/Assistant/`:
  - `AssistantExtra.swift`: sixth ready-made request, `writeVariation`; its icon is in `App/Sources/IdeaRow.swift`.
  - `AssistantHints.swift`: `kind(of:)` finds requests for new bars or a variation by their words; how to write them goes with the question.
  - `AssistantUnfinished.swift` (new): bars of a variation left as they were, new bars with an empty voice. `AssistantConversation.answer` asks for them once, then says so in a note.
  - `BarText.swift`, `loudness(after:in:)`: notes in an empty voice are as loud as the nearest 4 bars usually are.
  - `scripts/ai-check.py`: `intro`, `variation`, `judge_music`. Tests, README, AGENTS.md (one command line), plan, tested-prompt and progress.md go with it.

## 4. In progress
S9.15 (ask about no bar, so the whole song) is built to the user's pick, A and 1a: `AskPanelViewController.swift`, `QuestionBox.swift`, `ScoreViewController.onPlacedByHand`, tests in `AskWholeSongTests`. S9.14 (`f20db44`) and S9.15 are committed, pushed and in the installed app (27 December, 13:35).

S9.13 waits for the user to try the four requests in the installed app. What they heard as wrong in Qwen4's clips is fixed (`SimplerBars.swift`, `AssistantHints.swift`, `AssistantPrompt.swift`, `ai-check.py`), and they say the new clips are fine. The fix is committed (`0f6ba18`) and pushed. See S9.13 in progress.md.

## 5. Verification
- `scripts/check.sh` on S9.12: **`ALL CHECKS PASSED`**. Engine: 942 tests in 64 suites. App: 483 passed, 0 failed, 0 skipped (462 tests). Log: `out/s912/check-commit.log`.
- Saved AI answers judged again, free (`scripts/ai-check.py --only intro,variation --again out/ai-check/<folder>`): Sol 11 of 11 with the final wording (`2026-12-26-233227`); Qwen4 4 of 8 (`-232821`).
- Light and dark pictures looked at: `out/s912/{empty,intro,variation}-{light,dark}.png`. Red-first logs: `out/s912/red/`.
- The music was judged by the user's ears; `judge_music` only checks rules.
- UNVERIFIED: the live checks asked "Give me a variation of bars 9–12"; the button's own words, "Write a variation of these bars", were only tested with saved answers. S9.12 hasn't been tried live inside the app window, only through `tabtool ask`.

## 6. Tried and failed
- Qwen4 without a nudge: 1 of 8, as it stops after one or two bars. Asking once for what is missing helped; it still gets lost in long calls ("too many tries") and once wrote over bars 1–4 instead of adding four. The plan sets no target for it in S9.12.
- Loudness from the nearest note: in Soft Spot that is an accent, so a whole intro came out *f*.
- More rules in `AssistantPrompt.swift`: it is at the edge of its size test. Rules for one kind of request go in `AssistantHints`. A test also forbids naming `set_finger`, `letRing` or `set_loudness` in the reminders for local models.
- Odd places (`SuspectPlaces`) for local models only: Sol then missed 2 of 5 planted mistakes in No Punctuation. Every model gets the list now.
- `ai-check.py --again <folder>` without `--only intro,variation` judges nothing and prints 0/0.
- `security add-generic-password … -w` typed by hand cuts a pasted key at 128 characters: use `out/s96/save-key.sh`.

## 7. Decisions
- The user chose: a variation changes the chosen bars and adds none; the line under it is "The same bars, played another way."; other new bars are asked for in one's own words.
- The user allowed up to $1.00 with Sol for S9.12; $0.48 was spent. For S9.13 the limit is $2.00 with Sol (27 December), once they say to start. AGENTS.md asks for their word, with a limit, before each paid run.
- An unfinished answer is asked about once only, so that a weak model can't use up the rounds.
- Earlier slices' choices are in the plan and progress.md under each slice.

## 8. Gotchas
- `references/` and `.vscode/` are the user's and stay untracked: `git add -A -- . ':!.vscode' ':!references'`.
- The user doesn't read Swift: plain English. UI changes start with mockups made by Sonnet, and only what they picked is built.
- Test key: Keychain service `tirando-spike`, account `openai`, passed on as `OPENAI_API_KEY`. The key saved in Tirando itself is the user's own and hasn't been used for checks.
- `ai-check.py` holds back $0.15 for each question under way, so it stops before the limit is reached.
- Quick loops (git-ignored): `out/s97/e.sh <Suite>…` (engine), `out/s97/t.sh <Suite>…` (app). Add `</dev/null` to commands; `ls` is aliased, use `/bin/ls`. Never run two xcodebuild builds at once.
- In the pictures the chat says "Bar 1" under the question: they are staged with `--ask`, which leaves the cursor there.
- Known and left alone: a removed note is squeezed in between its neighbours in the comparison (bar 10 in `variation-light.png`). The user was told, and offered more room.
- `~/Applications/Tirando.app` was built on 27 December at 01:01, with S9.12 and the fix of S9.13.
- LM Studio's server is running with Qwen4 loaded, for the user to try the app; stop both afterwards.

## 9. Next steps
0. S9.14 (cost and time in the chat) is built, see progress.md. Not committed yet: the user sees the pictures first. Installed on 27 December at 02:10.
1. The user tries the four requests in the installed app, on both songs, with Sol and Qwen4. Files they save go through `scripts/musescore-check.sh`.
2. Fix what is wrong (failing test first), then tick the first and third boxes of S9.13 in the plan.
3. Ask before pushing: the user's word to push was for S9.12.

## 10. Questions for the user
- How did the four requests go in the app window?
- Push the S9.13 commit?
- Remove the test key from the Keychain once S9.13 is done? Recommended: yes.
