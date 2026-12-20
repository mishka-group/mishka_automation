# Handoff: Knowledge fixes from the owner's first real run (2026-12-20)

The owner set up Settings, Knowledge on :4030 with `google:gemini-embedding-001` (connection
"Gemini key") and found four problems. Plan: #228.

## What landed

- **The reranker is optional on the page** (`Settings.Knowledge`, 07327177). While it is off,
  its part shows only Turn on a reranker; the form, Cancel and Turn it on appear on that press,
  so its required Model is checked only then and only under the reranker. Before, its form stood
  open with a primary Save the reranker as the page's last button, and the owner pressed it to
  keep the embeddings.
- **Tokens and cost when the provider counts none** (`Knowledge.Embedding`, 8131e811). Gemini's
  batch embed answer has no usage. A batch whose embedder answered 0 tokens counts its pieces'
  own tokens (what the start's estimate sums) at the model's llm_db price.
- **The provider's own reason** (`Embedder.ReqLlm`). A refusal is "The provider answered
  <status>: <its message>", with the key cut out wherever the provider repeated it, or "did not
  answer within N seconds". Each failed try is logged as one warning naming the space and model.
  429, 503 and 529 still snooze and are not failures.
- **Timeouts**: `receive_timeout` on the `req_llm` embedder (30 s; Google already had 30 s) and
  `job_timeout` on the embed trigger (2 min, `Embedding.job_timeout/1`), so a hung call ends and
  the job retries.

## What the "stuck" job was

Job 739979 started at 11:41:20 and the host was restarted at 11:41:22, so the job was lost with
its node and stayed `executing` until Oban Lifeline (`rescue_after` 30 min) or the hourly sweep
woke the space. No call hung. The timeouts above cover a call that does hang; a job lost with its
node still waits for Lifeline.

## The owner's run, finished

Lifeline took job 739979 back at 12:12:11; the last 43 pieces embedded in 14 s with 3,564
tokens and $0.0005346 counted by the new code ($0.15 a million tokens, llm_db). The first 128
pieces were embedded before the fix, so the space's tokens and cost were set once by hand in the
dev DB to its pieces' sum: 171 of 171 pieces, 15,295 tokens, $0.0023. The Knowledge page says
Find by meaning; "when can I talk to a human for help" found Support hours and the support desk
note through the meaning arm (2.6 s, most of it Gemini embedding the question).

## Open

- The hand check with a local model (TODO.md, #236); Gemini is done.
