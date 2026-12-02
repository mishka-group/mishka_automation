# 2026-11-30: wake and cancel through Ash signals

## Done (branch `feat/stage-0-ground-work`, all pushed)

- `MishkaAutomation.Signals` (Ash signals, hard rule 23): `:wait_ended`, `:run_cancelled`.
- `Wait :answer` / `:expire` emit `:wait_ended` (`Changes.EmitWaitEnded` computes the payload);
  `Run :wake` listens inline. `Run :cancel` emits `:run_cancelled`; `Wait :close` listens inline
  on the `:open_of_run` read. `WakeRun` and `CloseWaits` are gone.
- Listener actions pass only through `signal_in/2`; a test shows nobody wakes a run by hand.
- `:ash_signals` compiler in `mix.exs`; `docs/agents/ash.md` lists the signals.

## Checks

- `mix ci` green (134 tests); `assert_emits_signal` covers both signals.

## Guessed

- Both listeners are inline, so a refusal rolls the emitter back; none needs AshOban delivery yet.

## Next

- [ ] The CMS host compiles with `compilers: [:ash_signals] ++ Mix.compilers()` so listeners
      across extensions are found once per build: done when it is a commit on mishka_cms#102's
      branch (generic, no extension named).
- [ ] A Jido agent that should hear a signal later gets a listener with
      `delivery: {AshOban.Signals, queue: :automation}`, written with the AI step (#18).

## Questions for the owner

- None.
