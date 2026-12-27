# Tirando handoff · 27 December 2026 (M9 done)

## 1. Goal
M9, AI assistant ([plan](plans/ai-assistant/plan.md)): done, S9.1 to S9.16. No next milestone is planned.

## 2. Status
S9.13 was finished on 27 December, without Ollama (the user's choice). They tried the four requests in the installed app, and they worked.

## 3. Done this session
- Committed: S9.1 `9723f42`, S9.2 `359befa`, S9.3 `bc968af`, S9.4 `e4fd573`, S9.5 `6c72970`, S9.6 `dc3e960`, S9.7 `71fe1dd`, key to the marks `5c2dfc9`, S9.8 `4d96e2e`, S9.9 `1f95d34`, S9.10 `abd748d`, S9.11 `a6483fe`. S9.12 `c5f7549`. All pushed.
- S9.12, engine files in `Packages/TabKit/Sources/TabKit/Assistant/`:
  - `AssistantExtra.swift`: sixth ready-made request, `writeVariation`; its icon is in `App/Sources/IdeaRow.swift`.
  - `AssistantHints.swift`: `kind(of:)` finds requests for new bars or a variation by their words; how to write them goes with the question.
  - `AssistantUnfinished.swift` (new): bars of a variation left as they were, new bars with an empty voice. `AssistantConversation.answer` asks for them once, then says so in a note.
  - `BarText.swift`, `loudness(after:in:)`: notes in an empty voice are as loud as the nearest 4 bars usually are.
  - `scripts/ai-check.py`: `intro`, `variation`, `judge_music`. Tests, README, AGENTS.md (one command line), plan, tested-prompt and progress.md go with it.

## 4. In progress
Nothing. S9.16, three small fixes the user asked for (plan and progress.md, S9.16), was committed, pushed and installed on 27 December.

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
- Test key: removed from the Keychain on 27 December, as the user asked. A paid check needs a new one, saved with `out/s96/save-key.sh` (service `tirando-spike`, account `openai`) and passed on as `OPENAI_API_KEY`. The key saved in Tirando itself is the user's own and hasn't been used for checks.
- `ai-check.py` holds back $0.15 for each question under way, so it stops before the limit is reached.
- Quick loops (git-ignored): `out/s97/e.sh <Suite>…` (engine), `out/s97/t.sh <Suite>…` (app). Add `</dev/null` to commands; `ls` is aliased, use `/bin/ls`. Never run two xcodebuild builds at once.
- In the pictures the chat says "Bar 1" under the question: they are staged with `--ask`, which leaves the cursor there. A saved chat with `"about": "bars 9-12"` selects those first.
- Known and left alone: in the comparison a red "rings no more" line can cross the next number on its string.
- `~/Applications/Tirando.app` was built on 27 December at 15:42, with everything up to S9.16.
- LM Studio: Qwen4 is unloaded and the server stopped, as before S9.13. App tests may close the user's open Tirando (not certain): run them when it is closed.

## 9. Next steps
1. Ask the user what comes next.
2. Optional, if they want it: one paid question to compare the cost shown with OpenAI's usage page.

## 10. Questions for the user
- None.
