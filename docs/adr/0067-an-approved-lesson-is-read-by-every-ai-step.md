# 67. An approved lesson is read by every AI step in its reach

2026-12-24, for #338. A reviewer's reason could be kept as a lesson (#314), but a step read lessons only
when a person had turned "Add notes and lessons" on in its Setup. No template does, so an approved
lesson changed nothing for most workflows, and the page would have said "The next run reads it" of a
lesson nobody read.

## The decision

- A step that asks a model reads the approved lessons in its reach before it asks, unless its own
  settings say `notes.lessons: false` ("Read approved lessons" in its Setup). Notes stay as they were:
  read only with `notes.on`.
- A person decides twice what a step reads: they approve the lesson and pick its reach (the step whose
  answer was judged, its workflow, its project or the site). No lesson is read before that.
- A step's reach is the step in every run of its workflow. The lesson keeps what it is about
  (`about_workflow_id`, `about_step_id`), so it can be narrowed to it from anywhere.
- The twenty newest are read. Lessons are data in the request, said to be data, as notes are.
- The fingerprint of a step (`AI.Evals.Fingerprint`) holds the lessons in its reach, so an eval result
  made before a lesson is not taken for one made with it.
- The night proposes from what people said was wrong, and nobody but a person approves. What a lesson
  changed is told as two counts with "Other things changed too", never as a percent or a proof.

## What it costs

- One read a step that asks a model, more when it has lessons: its reads are kept with the run.
- A prompt grows by the lessons in reach. A lesson that no longer helps is retired on the page.
- Turning lessons off is a change of the step, so it goes through a publish as any other.
