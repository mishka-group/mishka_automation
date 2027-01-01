# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.UrlToDraft do
  @moduledoc """
  What the tests of the template "A URL to a draft blog post, with approval" (#269) share: its
  models on the stand-in provider, the template made and published, a run of it, the answers of the
  model and of the person. `ctx` holds `:site`, `:admin` and, for the model's answers,
  `:stand_in`. The blog is `MishkaAutomation.Test.BlogDesk`.
  """

  import ExUnit.Assertions, only: [assert: 1]
  import MishkaAutomation.Test.{Case, Engine, Factory}

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{Run, Scope, Wait}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Triggers.Secret

  @key "url_to_draft"
  @url "http://93.184.215.14/news/mugs"
  @page """
  <html lang="en"><head><title>Blue mugs are back</title></head>
  <body><nav><a href="/">Home</a></nav>
  <h1>Blue mugs are back</h1><p>The blue mug is in stock again from Monday.</p>
  <p>It holds 350 ml and costs 12 euros.</p></body></html>
  """
  @facts %{
    "title" => "Blue mugs are back",
    "points" => ["In stock from Monday", "350 ml, 12 euros"],
    "language" => "en"
  }
  @draft "<p>The blue mug is back on Monday.</p>"

  @doc "The address the runs start with: a public one, which the stub answers."
  @spec url() :: String.t()
  def url, do: @url

  @doc "The site's `default` and `fast_cheap` jobs on one stand-in, the fallback the cheaper model."
  @spec models!(struct(), struct(), map()) :: %{stand_in: term()}
  def models!(site, admin, prices \\ %{}) do
    stand_in = AI.stand_in!()
    base = [actor: admin, tenant: site.id]
    %{models: models} = AI.provider!(stand_in, [fallback: true, prices: prices] ++ base)

    [
      job: "fast_cheap",
      model_id: models["stand-in-small"].id,
      fallback_id: models["stand-in-large"].id
    ]
    |> Kernel.++(base)
    |> Generator.model_job()
    |> Generator.generate()

    %{stand_in: stand_in}
  end

  @doc """
  The template made from the gallery with `answers`, published, at level 2, where it starts.
  """
  @spec made!(map(), map()) :: struct()
  def made!(ctx, answers \\ %{}) do
    answers = Map.merge(%{"approver" => "user:" <> ctx.admin.id}, answers)
    workflow = MishkaAutomation.create_from_template!(@key, %{answers: answers}, opts(ctx))
    assert workflow.draft_problems == []
    {:ok, published} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
    published
  end

  @doc "A run of `workflow` started with `url`, once the engine did what it can."
  @spec run!(map(), struct(), String.t()) :: struct()
  def run!(ctx, workflow, url \\ @url) do
    run = start_run!(%{workflow_id: workflow.id, input: %{"url" => url}}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  @doc "As `run!/3`, once its failed step had its last try."
  @spec tried!(map(), struct(), String.t()) :: struct()
  def tried!(ctx, workflow, url \\ @url), do: ctx |> run!(workflow, url) |> last_try!(ctx)

  @doc "The run once each wait before a failed step's next try ended at once, as if its time had come."
  @spec last_try!(struct(), map()) :: struct()
  def last_try!(%{state: :waiting} = run, ctx) do
    run.id
    |> timer!(ctx)
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
    ctx |> reload(run) |> last_try!(ctx)
  end

  def last_try!(run, _ctx), do: run

  defp timer!(run_id, ctx) do
    Wait
    |> Ash.Query.filter(run_id == ^run_id and state == :open and kind == :timer)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false, not_found_error?: true)
  end

  @doc "The run as the database has it now."
  @spec reload(map(), struct()) :: struct()
  def reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  @doc "Every page the net step fetches holds `body`."
  @spec page!(String.t()) :: :ok
  def page!(body \\ @page), do: stub_net(&Plug.Conn.send_resp(&1, 200, body))

  @doc "The model's next answer: the page's facts."
  @spec facts!(map(), map()) :: :ok
  def facts!(ctx, facts \\ @facts),
    do: AI.expect_call(ctx.stand_in, {:text, JSON.encode!(facts), usage: %{in: 100, out: 50}})

  @doc "The model's next answer: the draft, its text and its title."
  @spec writes!(map(), String.t(), String.t()) :: :ok
  def writes!(ctx, text \\ @draft, title \\ @facts["title"]) do
    draft = JSON.encode!(%{"title" => title, "text" => text})
    AI.expect_call(ctx.stand_in, {:text, draft, usage: %{in: 100, out: 50}})
  end

  @doc "The run's open wait."
  @spec card!(map(), struct()) :: struct() | nil
  def card!(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  @doc "Answers the run's card as the site's admin, and runs on."
  @spec answer!(map(), struct(), map()) :: struct()
  def answer!(ctx, run, answer) do
    ctx
    |> card!(run)
    |> MishkaAutomation.answer_wait!(answer, opts(ctx))

    drain()
    reload(ctx, run)
  end

  @doc "A signed webhook of `workflow`, added as on the Triggers tab, that the site trusts, with the `:secret` of its signature."
  @spec trusted_webhook!(map(), struct()) :: %{trigger: struct(), secret: String.t()}
  def trusted_webhook!(ctx, workflow) do
    added =
      MishkaAutomation.add_trigger!(
        %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts(ctx)
      )

    {:ok, trusted} = Scope.update(added, :trust, ctx.admin)
    %{trigger: trusted, secret: added.__metadata__.secret}
  end

  @doc "`conn` with the headers of a call of `body` signed with `secret`, as a sender makes them."
  @spec signed(Plug.Conn.t(), String.t(), String.t()) :: Plug.Conn.t()
  def signed(conn, secret, body) do
    at = to_string(System.system_time(:second))

    conn
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Plug.Conn.put_req_header("x-mishka-timestamp", at)
    |> Plug.Conn.put_req_header(
      "x-mishka-signature",
      "sha256=" <> Secret.signature(secret, at, body)
    )
  end

  @doc """
  Says yes to the card that asks before the run opens `url`, an address that came by a webhook, and runs on.
  """
  @spec opens!(map(), struct(), String.t()) :: struct()
  def opens!(ctx, run, url \\ @url) do
    %{purpose: :level_gate, decision: decision} = card!(ctx, run)
    assert decision["why"] =~ "decide where this call goes"
    assert inspect(decision) =~ url
    answer!(ctx, run, %{"answer" => "approved"})
  end

  @doc """
  "Ask for changes" with `note`, back to the writing step.
  """
  @spec changes(String.t()) :: map()
  def changes(note), do: %{"answer" => "changes", "back_to" => "write", "note" => note}

  @doc "What the model was sent: the step's one message, and its system prompt."
  @spec asked(map()) :: {String.t(), String.t()}
  def asked(ctx) do
    %{body: body} = AI.assert_asked(ctx.stand_in)
    {said(body["messages"]), inspect(body["system"])}
  end

  defp said([%{"content" => content}]) when is_binary(content), do: content
  defp said([%{"content" => [%{"text" => text}]}]), do: text
end
