# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AskedDocument do
  @moduledoc """
  The page editor's tools (`MishkaCmsBuilder.AgentDocument`: `builder:document:read` and `:apply`) for a
  run of the site's assistant (`MishkaAutomation.AI.Assistant`), asked by the hub before it runs a tool
  (`MishkaAutomation.Hub.Call`).

  A call of any other run, of an outside agent or of a person's workflow is `:none`: it runs as the
  tool runs, held by the document's "agents on" switch. A run an answer names goes through the
  builder's door (`MishkaAutomation.Builder.Door.run/4`) with that page's ask instead, on the node of
  the page. The builder holds it to that person's own right, to the one document they have open and to
  the time the answer works, and turns no switch on.

  What an apply made is kept on the answer in words (`MishkaAutomation.Builder.PageChanged`), and what
  was refused with why, as `MishkaAutomation.Resources.Actions.BuilderAgent` does for a workflow. An
  apply reads the document before it and after it, for the names of what changed, and answers under
  `placed` where each new or moved element stands now, so a model that meant another place can move it.

  ## Pictures

  A picture of the library that an edit names is written out before the edit is made
  (`MishkaAutomation.Builder.Pictures.fill/2`), for the assistant (`run/3`) and for every other caller
  (`pictured/3`), as the person the call is for. The assistant may not bring another: an address that is
  neither in the document nor in what people wrote in the last messages of the talk was made up, and the
  call is refused with a sentence.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Builder.{Door, PageChanged, Pictures, Subject}
  alias MishkaAutomation.Hub.{AnswerData, Error}

  @document MishkaCmsBuilder.AgentDocument
  @through [:read_document, :apply_ops]
  @arguments ~w(source id draft_id node_id status label ops dry_run)a
  # The messages of the talk a person's own address of a picture may be in: what the model is sent, the
  # message it answers and its answer.
  @talk 8

  @typedoc "As `AshAi.Tools.execute/4` answers, its data made JSON."
  @type answer :: {:ok, map(), map()} | {:error, String.t()}

  @doc "Runs `tool` (an `AshAi.Tool`) for the assistant's answer that called it, or `:none`. See the moduledoc."
  @spec run(map(), map(), map()) :: :none | answer()
  def run(%{resource: @document, action: %{name: name}}, args, context) when name in @through do
    case answer(context) do
      nil -> :none
      answer -> name |> through(given(args), answer, context) |> told()
    end
  end

  def run(_tool, _args, _context), do: :none

  @doc """
  Whether the edit `args` of the assistant's answer would be taken, before a person is asked about it:
  tried on the page (`dry_run`), which changes nothing. One that would be refused is kept on the answer as
  any other. `:none` for a call that is not an edit of the assistant's.
  """
  @spec checked(map(), map(), map()) :: :none | :ok | {:error, String.t()}
  def checked(%{resource: @document, action: :apply_ops}, args, context) do
    with %{} = answer <- answer(context),
         given = given(args),
         {:error, error} <- through(:apply_ops, Map.put(given, :dry_run, true), answer, context) do
      tried(answer, given[:label], sentence(error))
      told({:error, error})
    else
      nil -> :none
      {:ok, _it_would_do} -> :ok
    end
  end

  def checked(_tool, _args, _context), do: :none

  @doc """
  `args` of `tool` with the pictures its edits name written out, for a call that is not the assistant's;
  those of any other tool as they are.
  """
  @spec pictured(map(), map(), map()) :: {:ok, map()} | {:error, String.t()}
  def pictured(
        %{resource: @document, action: %{name: :apply_ops}},
        %{"input" => %{"ops" => ops} = input} = args,
        context
      ) do
    read = fn ->
      @document
      |> Ash.ActionInput.for_action(
        :read_document,
        input |> given() |> Map.take([:source, :id, :draft_id, :status]),
        actor: context.actor,
        tenant: context.tenant,
        context: context.context
      )
      |> Ash.run_action()
    end

    case Pictures.fill(ops, person(context, read)) do
      {:ok, %{sent: sent}} -> {:ok, put_in(args, ["input", "ops"], sent)}
      {:error, sentence} -> {:error, Error.because(sentence)}
    end
  end

  def pictured(_tool, args, _context), do: {:ok, args}

  # Who the call is for, as the library is read.
  defp person(%{actor: actor, tenant: tenant} = context, document) do
    %{
      actor: actor,
      site_id: Map.get(actor || %{}, :site_id) || tenant,
      origin: get_in(context, [:context, :shared, :automation_origin]),
      document: document
    }
  end

  @doc """
  Keeps on the assistant's answer that an apply was refused before it ran (`"hub:checks"`), and why;
  nothing for a call that is not the assistant's.
  """
  @spec refused(map(), map(), String.t()) :: :ok
  def refused(%{user: person, site_id: site_id, origin: %{run_id: run_id}}, args, why)
      when is_binary(run_id) and is_binary(site_id) do
    context = %{
      actor: person,
      tenant: site_id,
      context: %{shared: %{automation_origin: %{run_id: run_id}}}
    }

    with %{} = answer <- answer(context), do: tried(answer, given(args)[:label], why)
    :ok
  end

  def refused(_caller, _args, _why), do: :ok

  defp answer(
         %{context: %{shared: %{automation_origin: %{run_id: run_id}}}, actor: actor} = context
       )
       when is_binary(run_id) do
    site_id = Map.get(actor || %{}, :site_id) || context.tenant

    with true <- is_binary(site_id),
         %{state: :working, document_kind: kind} = answer <-
           AssistantMessage.of_run(run_id, site_id),
         true <- kind in Subject.Section.kinds() do
      answer
    else
      _not_the_assistants -> nil
    end
  end

  defp answer(_context), do: nil

  defp given(%{"input" => %{} = input}), do: given(input)

  defp given(args) do
    for key <- @arguments, {:ok, value} <- [Map.fetch(args, to_string(key))], into: %{} do
      {key, value}
    end
  end

  defp through(:apply_ops, args, answer, context) do
    with {:ok, before} <- document(answer, context),
         {:ok, %{sent: sent, said: said}} <-
           Pictures.fill(args[:ops], person(context, fn -> {:ok, before} end)),
         :ok <- given_pictures(args[:ops], before, answer),
         {:ok, landed} <-
           door(:apply_ops, %{args | ops: Pictures.resized(sent, before.heex)}, answer, context),
         {:ok, placed} <- landed(args, said, {before, landed}, answer, context) do
      {:ok, placed}
    else
      {:error, error} ->
        if !args[:dry_run], do: tried(answer, args[:label], sentence(error))
        {:error, error}
    end
  end

  defp through(:read_document, args, answer, context),
    do: door(:read_document, args, answer, context)

  defp landed(%{dry_run: true}, _said, {_before, landed}, _answer, _context), do: {:ok, landed}

  defp landed(_args, said, {before, landed}, answer, context) do
    with {:ok, after_it} <- document(answer, context) do
      noted(answer, PageChanged.lines(said, before, after_it), landed)
      {:ok, Map.put(landed, :placed, PageChanged.placed(said, before, after_it))}
    end
  end

  # A model's own address of a picture would be drawn as a broken one.
  defp given_pictures(ops, %{heex: heex}, answer) do
    case Pictures.unknown(ops, heex, fn -> words(answer) end) do
      nil ->
        :ok

      address ->
        {:error,
         plain(
           "default",
           gettext_noop(
             "{$address} is not a picture of this site. Take one with media.find and write its media:<id>, or leave the picture out and say so."
           ),
           address: String.slice(address, 0, 200)
         )}
    end
  end

  defp words(%{document_kind: kind, document_id: id, site_id: site_id}) do
    AssistantMessage
    |> Ash.Query.for_read(:of_document, %{document_kind: kind, document_id: id},
      tenant: site_id,
      authorize?: false
    )
    |> Ash.Query.select([:role, :text])
    |> Ash.Query.limit(@talk)
    |> Ash.read!(page: false)
    |> Enum.filter(&(&1.role == :person))
    |> Enum.map_join(" ", & &1.text)
  end

  defp document(%{document_kind: kind, document_id: id} = answer, context),
    do: door(:read_document, %{source: kind, id: id}, answer, context)

  defp door(action, args, answer, context) do
    Door.run(answer.ask, action, args,
      actor: context.actor,
      tenant: context.tenant,
      context: context.context
    )
  end

  # Edits that leave the document as it was make no undo step, so nothing landed.
  defp noted(_answer, _lines, %{history_id: nil}), do: :ok

  defp noted(answer, lines, %{history_id: step_id}) do
    {changed, parts} = Enum.unzip(lines)
    written(answer, :landed, %{changed: changed, parts: parts, step_id: step_id})
  end

  defp tried(answer, label, why),
    do: written(answer, :refused, %{tried: Enum.filter([label, why], &is_binary/1)})

  defp written(answer, action, params) do
    answer
    |> Ash.Changeset.for_update(action, params, tenant: answer.site_id, authorize?: false)
    |> Ash.update!()
  end

  defp told({:ok, answer}), do: {:ok, AnswerData.json(answer), answer}
  defp told({:error, sentence}) when is_binary(sentence), do: {:error, Error.because(sentence)}

  defp told({:error, error}) do
    case Error.own_words(error) do
      nil -> {:error, AshAi.Tool.Errors.format(error)}
      sentence -> {:error, Error.because(sentence)}
    end
  end

  defp sentence(sentence) when is_binary(sentence), do: sentence

  defp sentence(error) do
    error
    |> List.wrap()
    |> Enum.flat_map(&(Map.get(&1, :errors) || [&1]))
    |> Enum.map(&(Error.own_words(&1) || Map.get(&1, :message)))
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.join(" ")
    |> case do
      "" -> nil
      why -> why
    end
  end
end
