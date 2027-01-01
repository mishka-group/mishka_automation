# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Notify do
  @moduledoc """
  Puts a notification in the bell of the people it names, through the core's notifications
  (`MishkaCmsCore.Notify.deliver/2`), then goes on as `sent`.

  `to` names them as a card names who answers it (`MishkaAutomation.StepType.Human`), each
  `user:<id>`, `role:<name>` (the members of the run's project holding at least that role) or
  `permission:<name>` (the people of the run's site holding it), resolved as a card's are
  (`MishkaAutomation.Decisions.Notices.audience/3`). It tells only the run's site: a `user:` of
  another site is left out (a master, who has no site, is told). `title` and `text` may hold
  `{{path}}` placeholders, filled from the run (`MishkaAutomation.StepType.Helpers.written/2`).

  The notification is of the type `automation:step:notify`, so a site may turn these off in its
  notification settings and a person for themselves (`MishkaCmsCore.Notify.setting_key/1`). It
  names the person who started the run as its actor, the run and the step in its metadata.

  The step itself sends nothing (`repeat: :ours`): it resolves whom to tell and answers one effect
  (`MishkaAutomation.Effect`), which the engine writes once with the step's settle and delivers
  once (`deliver/2`) with the step's key, so a step run again after a crash or a retry tells
  nobody twice.

  It changes the site and nothing outside it, a row in each person's bell (`effect: :undoable`,
  as a signal step's): it runs at the levels where a change on the site runs alone
  (`MishkaAutomation.Trust.Gate`), and a sandbox run writes down what it would send and tells
  nobody.

  ## Telemetry

  `[:mishka_cms, :automation_notify, :sent]` (`sent_event/0`) with `%{count: 1}` and `:site_id`,
  `:run_id`, `:step_id` and `:names` (how many names `to` holds) after the notification was handed
  to the core, when its effect is delivered.
  """

  use MishkaAutomation.StepType,
    key: "cms.notify",
    label: "Notify people",
    summary: "Puts a notification in the bell of the people it names.",
    kind: :tool,
    effect: :undoable,
    repeat: :ours,
    outcomes: ["sent"],
    settings: MishkaAutomation.StepType.Notify.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Decisions.{Notices, People}
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Tools.Handed

  @sent [:mishka_cms, :automation_notify, :sent]
  @type_name "automation:step:notify"

  @impl MishkaAutomation.StepType
  @doc "A person who asks for a notification seldom calls it one."
  def asked_by,
    do: "tell me, let me know, show me, send me one message, report, alert, remind, inbox"

  defmodule Settings do
    @moduledoc """
    Who is told (`user:<id>`, `role:<name>` or `permission:<name>`, as a card names who answers),
    the notification's title and its text; `{{path}}` takes a value of the run.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :to, list(),
        enforce: true,
        derives:
          "sanitize(uniq) validate(list, not_empty, max_len=20, each=[string, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$])",
        doc:
          "Who is told: a list of `user:<id>`, `role:<name>` (viewer, runner, editor or publisher) or `permission:<name>`."

      field :title, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :text, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=2000])"
    end
  end

  defmodule Output do
    @moduledoc "What a notify step hands on: whom it told and what."
    use GuardedStruct

    guardedstruct do
      field :to, list(String.t()),
        derives: "validate(list)",
        doc: "The names it told, as `to` holds them."

      field :title, String.t(), derives: "validate(string)", doc: "The title, filled."
      field :text, String.t(), derives: "validate(optional=[string])", doc: "The text, filled."
    end
  end

  @doc "The telemetry event of a notification sent, see the moduledoc."
  @spec sent_event() :: [atom()]
  def sent_event, do: @sent

  @impl MishkaAutomation.StepType
  @doc "Whom it told and what."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "Its Setup picks who is told from the site's people (`MishkaAutomation.Builder.NotifySetup`)."
  def setup_form, do: MishkaAutomation.Builder.NotifySetup

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{to: gettext("Who is told"), title: gettext("Title"), text: gettext("Text")}

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: whom it would tell, and its title and text, filled."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context), do: sent(settings, context[:data] || %{})

  @impl MishkaAutomation.StepType
  @doc "An output like a real one, so the steps after it read its fields in the sandbox."
  @spec sample(struct(), map()) :: map()
  def sample(settings, context), do: sent(settings, context[:data] || %{})

  @impl MishkaAutomation.StepType
  @doc """
  The notification as the card a person lets the step run on says it: who is told, by the words a
  card says who answers it (`MishkaAutomation.Decisions.People.who/2`, a person of the site by
  name, one query for them all), its title and its text, filled from the run, a secret hidden.
  """
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What it sends")
    shown = sent(settings, Lines.received(data))

    said =
      for {name, value} <- [
            {gettext("Who is told"), People.who(settings.to, named(settings.to, context))},
            {gettext("Title"), shown["title"]},
            {gettext("Text"), shown["text"]}
          ],
          value not in [nil, ""],
          do: {name, value}

    %{
      prompt: plain("default", gettext_noop("A notification in the bell"), []),
      body: said |> Handed.lines(place) |> Enum.join("\n"),
      look: Handed.listed(said, place),
      handed: settings |> sent(data) |> Handed.seal()
    }
  end

  # The people `to` names, by id: a card is read by others than the run's person, so a master goes
  # by "A master", and who the notification leaves out, a person of another site, by no name.
  defp named(to, context),
    do:
      for(
        user <-
          people(People.named_ids(%{asked: to}), context[:site_id], [:id, :email, :name, :site_id]),
        into: %{},
        do: {user.id, %{name: MishkaAutomation.People.shown(user, nil)}}
      )

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, %{site_id: site_id, run_id: run_id} = context)
      when is_binary(site_id) and is_binary(run_id) do
    output = sent(settings, data)
    audience = settings.to |> Notices.audience(site_id, run_id) |> on_site(site_id)

    made =
      MishkaAutomation.StepType.Made.line(
        plain("default", gettext_noop("A notification was put in the bell: {$title}"),
          title: output["title"]
        )
      )

    {:ok,
     %{
       outcome: "sent",
       output: Map.put(output, "made", [made]),
       effects: effects(output, audience, settings, context)
     }}
  end

  def run(_params, _context),
    do: {:error, %{message: gettext("A notification is sent only from a run."), retryable: false}}

  defp sent(settings, data),
    do: %{
      "to" => settings.to,
      "title" => Helpers.written(settings.title, data),
      "text" => Helpers.written(settings.text, data)
    }

  defp effects(_output, [], _settings, _context), do: []

  defp effects(output, audience, settings, context),
    do: [
      %{
        payload: %{
          "title" => output["title"],
          "text" => output["text"],
          "step_id" => context[:step_id],
          "actor_id" => actor_id(context[:actor]),
          "names" => length(settings.to),
          "users" => Keyword.get(audience, :users, []),
          "tenant_permissions" => Keyword.get(audience, :tenant_permissions, [])
        }
      }
    ]

  defp actor_id(%{id: id}), do: id
  defp actor_id(_nobody), do: nil

  @impl MishkaAutomation.StepType
  @doc """
  Delivers the notification a step answered (`MishkaAutomation.Effect`): hands it to the core
  (`MishkaCmsCore.Notify.deliver/2`) with the step's key. A plugin of the core that stopped it is
  not a failure.
  """
  @spec deliver(map(), map()) :: :ok | {:error, term()}
  def deliver(payload, %{site_id: site_id, run_id: run_id, key: key}) do
    audience =
      Enum.reject(
        [users: payload["users"] || [], tenant_permissions: payload["tenant_permissions"] || []],
        fn {_key, value} -> value == [] end
      )

    MishkaCmsCore.Notify.deliver(
      %{
        type: @type_name,
        title: payload["title"],
        body: payload["text"],
        icon: "hero-bell",
        source: "mishka_automation",
        metadata: %{"run_id" => run_id, "step_id" => payload["step_id"]}
      },
      audience ++ [site_id: site_id, actor: payload["actor_id"], dedup_key: key]
    )
    |> handed(payload, site_id, run_id)
  end

  defp handed({:error, :suppressed}, _payload, _site_id, _run_id), do: :ok
  defp handed({:error, reason}, _payload, _site_id, _run_id), do: {:error, reason}

  defp handed({:ok, _sent}, payload, site_id, run_id) do
    :telemetry.execute(@sent, %{count: 1}, %{
      site_id: site_id,
      run_id: run_id,
      step_id: payload["step_id"],
      names: payload["names"]
    })
  end

  # The users named by id are kept only when `people/3` finds them; permission holders are the
  # site's by `Notify` itself.
  defp on_site(audience, site_id) do
    case for id <- Keyword.get(audience, :users, []), {:ok, id} <- [Ecto.UUID.cast(id)], do: id do
      [] ->
        audience

      ids ->
        case people(ids, site_id, [:id]) do
          [] -> Keyword.delete(audience, :users)
          kept -> Keyword.put(audience, :users, Enum.map(kept, & &1.id))
        end
    end
  end

  # Those of the accounts `ids` that belong to the site or to none (a master), in one query.
  defp people([], _site_id, _fields), do: []

  defp people(ids, site_id, fields) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(id in ^ids and (site_id == ^site_id or is_nil(site_id)))
    |> Ash.Query.select(fields)
    |> Ash.read!(authorize?: false)
  end
end
