# 75. A changed prompt answers beside the live one

2026-12-25, for #339. A prompt's examples say how it does on what somebody thought of. What the runs meet next week
is something else, and a person who publishes a prompt wants to know that too, before anybody gets its answer.

## The decision

- A draft's step can run **in shadow**: after a run of the live version, the draft's step is asked the same, and the
  checks of the live step read both answers. What is compared is the first answer of each, before any round to fix it.
- It is a **trial**, the one evals use: a hidden copy of the workflow in which every other step answers what it
  answered in that run. Nothing but this step's model is asked, nothing is sent and nothing is changed, and the notes,
  lessons, fence and caps are those of a run.
- It runs **after** the run, in a job of its own each minute, five runs at most. A run is never slower for it and
  never sees the other answer.
- A person who may edit the workflow starts it, for 1 to 200 runs, and it ends by itself: after as many runs, when
  the draft's step changes, when another version goes live, when a budget holds the model.
- What evals may spend in a month pays for it. One limit for everything that is asked to compare is one a person can
  keep in mind, and a shadow can then never hold a workflow's own runs.
- It needs a check on the live step. With none there is nothing to compare by, and it says so before it starts.
- The draft's answers are not kept, only what the checks said of them: a run's texts would else stand in two places,
  and a run that is deleted would leave one of them.
- It publishes nothing and stops nothing. Its counts stand on Prompt versions and in the publish window.

## A prompt a model proposes

- It reads the instructions, the prompt and the lesson, and **no example**, not even an open one: what judges a prompt
  is never what it was written from. Its text is searched for eight words in a row of an example all the same.
- A person reads it as a difference, changes it and saves it. It may be a quarter longer than the instructions with the
  lesson under them, for a prompt that grows with every lesson is read less well.

## What it costs

- One more call of the step's model a run, and what the checks of the step ask.
- One read a minute for each shadow that runs, by the index of its site and state.
