# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.API.Card do
  @moduledoc """
  The decision card an extension opens (`MishkaAutomation.API.ask_person/1`, #45): a
  `MishkaAutomation.Wait` of purpose `:extension`, of the card class `extension`
  (`MishkaAutomation.CardClass.Extension`), with no run, in Decisions with every other card.

  ## A request

    * `site_id`, `extension` (the extension's own key, as `"my_shop"`), `key` (what the card is
      about, the extension's own words for it), `title` and `question`: needed.
    * `asks`: who may answer, `"user:<id>"` or `"permission:<name>"`, at least one. Whoever holds
      all of Automation on the site, and a master, may answer too
      (`MishkaAutomation.Decisions.Audience`). A person asked needs the Decisions permission too
      (`admin:dashboard:automation:decision`), since the card is answered there.
    * `not_by`: the id of a person who may not answer it, whoever they are: the one who asks, when it
      takes two people.
    * `why`: why a person is asked, the card's "Why it asks"; a general sentence without one.
    * `text`, more words under the question, and `link`, the extension's page about it, a path of
      the site's admin.
    * `workflow`: the name of the workflow the extension asks for, when it is one's: Decisions shows
      it where every card shows its workflow.
    * `fields`: none for Approve and Reject; else the form the person answers, as
      `MishkaAutomation.Schema` takes its fields.

  A key that already waits answers its card and opens no second one, also when two processes ask
  at the same instant: each asks in one transaction that holds a Postgres advisory lock on the
  key, so the second reads the first one's card. Queries: the lock, one read, and the insert.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Settings, as: Cards
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.{Schema, Shapes, Wait}

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :site_id, String.t(), enforce: true, derives: "validate(string, uuid)"

    field :extension, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=80)"

    field :key, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=200)"

    field :title, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=160)"

    field :question, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=1000)"

    field :asks, list(String.t()), enforce: true, derives: "validate(list, not_empty, max_len=50)"
    field :not_by, String.t(), derives: "validate(optional=[string, uuid])"
    field :text, String.t(), default: "", derives: "validate(string, max_len=10000)"
    field :link, String.t(), derives: "validate(optional=[string, max_len=500])"
    field :why, String.t(), derives: "validate(optional=[string, max_len=1000])"
    field :workflow, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :fields, list(map()), default: [], derives: "validate(list, max_len=20)"
  end

  @doc false
  def check(request) do
    cond do
      not Enum.all?(request[:asks] || [], &asked?/1) ->
        refuse(:asks, gettext("Name who may answer as user:<id> or permission:<name>."))

      not own_path?(request[:link]) ->
        refuse(:link, gettext("The link is a path of this site, such as /admin/dashboard."))

      true ->
        with {:ok, _form} <- Schema.builder(%{fields: request[:fields] || []}), do: {:ok, request}
    end
  end

  defp asked?("user:" <> id), do: match?({:ok, _id}, Ecto.UUID.cast(id))
  defp asked?("permission:" <> name), do: name != ""
  defp asked?(_other), do: false

  defp own_path?(nil), do: true
  defp own_path?(link), do: String.match?(link, ~r{\A/(?![/\\])[^\s\\]*\z})

  defp refuse(field, message),
    do: {:error, [%{field: field, action: field, message: message}]}

  @doc "Opens the card of `request`, or answers the one of its key that waits."
  @spec ask(map()) :: {:ok, Wait.t()} | {:error, term()}
  def ask(request) do
    with {:ok, asked} <- builder(request),
         do: Ash.transact(Wait, fn -> waiting_or_new(asked) end)
  end

  defp waiting_or_new(%{site_id: site_id, extension: extension, key: key} = asked) do
    lock(site_id, extension, key)

    case waiting(site_id, extension, key) do
      [card | _more] -> card
      [] -> with {:ok, card} <- open(asked), do: card
    end
  end

  defp lock(site_id, extension, key) do
    lock = Enum.join(["mishka_automation_extension_card", site_id, extension, key], ":")

    AshPostgres.DataLayer.Info.repo(Wait, :mutate).query!(
      "SELECT pg_advisory_xact_lock(hashtext($1))",
      [lock]
    )
  end

  defp open(%{site_id: site_id} = asked) do
    Wait
    |> Ash.Changeset.for_create(
      :open_extension,
      %{
        decision: decision(asked),
        title: asked.title,
        asked: asked.asks,
        remind_at: Helpers.remind_at(DateTime.utc_now(), Cards.get(site_id))
      },
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  defp decision(asked) do
    %{
      "kind" => if(asked.fields == [], do: "approval", else: "question"),
      "prompt" => asked.question,
      "title" => asked.title,
      "subject" => asked.question,
      "body" => asked.text,
      "chips" => [asked.extension],
      "next" => [],
      "back_to" => [],
      "may_send_back" => false,
      "why" =>
        asked.why || gettext("An extension asks a person before it goes on. It hears the answer."),
      "card_class" => "extension",
      "answered_by" => asked.asks,
      "not_by" => asked.not_by,
      "extension" => asked.extension,
      "key" => asked.key,
      "link" => asked.link,
      "workflow_name" => asked.workflow,
      "form" => form(asked.fields)
    }
  end

  defp form([]), do: nil
  defp form(fields), do: %{"fields" => Shapes.to_data(fields)}

  @doc "Closes the card `key` of `extension` on `site_id` that waits, with no answer; `why` stands on it."
  @spec withdraw(String.t(), String.t(), String.t(), String.t() | nil) :: :ok
  def withdraw(site_id, extension, key, why \\ nil) do
    site_id
    |> waiting(extension, key)
    |> Enum.each(fn card ->
      card
      |> Ash.Changeset.for_update(:withdraw, %{why: why}, tenant: site_id, authorize?: false)
      |> Ash.update!()
    end)
  end

  defp waiting(site_id, extension, key) do
    Wait
    |> Ash.Query.filter(
      purpose == :extension and state == :open and
        fragment("? ->> 'extension'", decision) == ^extension and
        fragment("? ->> 'key'", decision) == ^key
    )
    |> Ash.read!(action: :engine_read, tenant: site_id, authorize?: false, page: false)
  end

  @doc "What a person answered on a card of `extension`: `MishkaAutomation.API.answer/2`."
  @spec answer(String.t(), map()) :: {:ok, map()} | :other
  def answer(extension, %{
        card: %{
          purpose: :extension,
          decision: %{"extension" => extension, "key" => key},
          answer_kind: kind
        },
        answer: answer
      }) do
    {:ok,
     %{
       key: key,
       answer: kind,
       values: if(is_map(answer["answer"]), do: answer["answer"], else: %{}),
       note: answer["note"]
     }}
  end

  def answer(_extension, _data), do: :other
end
