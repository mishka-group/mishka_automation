# Handoff: the lesson writer reads what was repaired

2027-01-01, the first part of [#423](https://github.com/mishka-group/mishka_automation/issues/423). The design and its reasons:
[ADR 0107](../adr/0107-a-repair-becomes-a-lesson-that-waits.md).

- **Done**:
  - A check of a coding task that failed in one round and passed in a later one is read once by the model of the job
    `lesson_writer` and may become a lesson that waits (`CodingTask :teach`, `Coding.Tasks.Repairs`, `Learning.Writer`).
  - What a lesson rests on and every question to the writer are kept (`LessonEvidence`, `LessonReview`). The night's
    proposals use the same job, limit and rows.
  - A lesson an agent or a run writes, rewrites or brings back waits for a person, whatever its memory says.
  - A lesson that takes the place of another retires that one when it is approved.
  - The repository of a task and of a lesson is named with its code host (`Coding.Repositories.key/3`).
- **For the pages**: `Learning.Writer.line/1` (model, spent this month, limit), `LessonReview` (what came of each question and
  why), `LessonEvidence` by `note_id`, `Learning.Evidence.outside/2`. `said` and `why` are for pages alone, so they are no
  public attributes: select them.
- **Not built**: the same for an AI step's checks after a run, the links of a finding and the pages.
- **Migration**: one, `lesson_writer`, by `mix ash.codegen` in the host: two tables, `repository_key` and `taught_at` on coding
  tasks, `writer_model` on notes, one index on usages.
- **Guessed**: nothing.
- **Files for agents**: `CHANGELOG.md`, `GLOSSARY.md`, `docs/knowledge.md`, `docs/coding.md`, `docs/ai.md`,
  `docs/testing-plugins.md` and `docs/ai-security-review.md` updated.
- **Questions for the owner**: none here; they stand in the lane's report.
