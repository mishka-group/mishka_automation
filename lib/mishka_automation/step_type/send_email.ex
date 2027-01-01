# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.SendEmail do
  @moduledoc """
  Sends one email through the site's own mail provider (#156), the path a run's owner is told by
  (`MishkaAutomation.Resources.Notifiers.TellOwner`): `MishkaCmsCore.Mail.email/2`, then
  `MishkaCmsCore.Mail.deliver/2` with the purpose `"automation_step"`. Its `to`, `subject` and
  `body` may hold `{{path}}` placeholders, filled from the run
  (`"Welcome, {{input.user.name}}"`).

  `to` names an address, a person (`user:<id>`), the members of the project with a role
  (`role:<name>`) or who started the run (`starter`), one or several separated by commas
  (`MishkaAutomation.StepType.SendEmail.Recipients`). Each of them gets an email of their own, at
  most a hundred a step. A person with no confirmed address, or of another site, is left out and a line
  of the output says how many were; with nobody left the step fails and sends nothing.

  The step itself sends nothing (`repeat: :ours`): it fills the email and answers one effect for each
  who gets it (`MishkaAutomation.Effect`), which the engine writes once with the step's settle and
  delivers once (`deliver/2`) with the effect's key as the email's `idempotency_key`, so a step run
  again after a crash, or a delivery tried again, never sends it twice. A site with no ready provider
  fails the delivery, which is tried again later.

  Its output holds a `made` line for each email, which a finished run lists under "What it produced".
  The run ends before the email is on its way, so the line says that it waits to be sent, and is
  written again once that is known (`answered/2`, `undelivered/3`): the provider took it, or why it
  was not sent.

  An email that names only people of the site (`reaches/1`, no address and no value of the run) goes by the
  workflow's level, also with words in it that somebody outside the site wrote (`MishkaAutomation.Guard.Floor`): then
  only staff get it, and a line above its text says whose words those are. Its HTML is the same text with every
  mark of it escaped, so no link, picture or form of theirs is drawn.

  It reaches outside the site (`effect: :outside`): a sandbox run writes the email down
  (`preview/2`) and sends nothing.
  """

  use MishkaAutomation.StepType,
    key: "cms.send_email",
    label: "Send an email",
    summary: "Sends one email through the site's mail provider.",
    kind: :tool,
    effect: :outside,
    repeat: :ours,
    outcomes: ["sent"],
    settings: MishkaAutomation.StepType.SendEmail.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  require Logger

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Guard.{Floor, Said}
  alias MishkaAutomation.Helpers.Email
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.StepRun
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaAutomation.StepType.SendEmail.Recipients
  alias MishkaAutomation.Tools.Handed
  alias MishkaCmsCore.Mail
  alias MishkaCmsCore.Mail.Delivery

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "mail, SMTP, newsletter, message"

  @key "cms.send_email"
  @most 100

  # The line of a step is written by the engine, never by a person.
  @engine %{private: %{ash_oban?: true}}

  defmodule Settings do
    @moduledoc "Whom the email goes to, its subject and its text; `{{path}}` takes a value of the run."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :to, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=5000)",
        doc:
          "Who gets it: an address, `user:<id>`, `role:<name>` (the project's members with that role) or `starter` (whoever starts the run, and the workflow's owner when a schedule or an event starts it). A comma between two."

      field :subject, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :body, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"
    end
  end

  defmodule Output do
    @moduledoc "What an email step hands on: the email it sent."
    use GuardedStruct

    guardedstruct do
      field :to, String.t(),
        derives: "validate(string)",
        doc: "The address it went to, with a comma between two."

      field :subject, String.t(), derives: "validate(string)", doc: "Its subject, filled."
      field :made, list(), derives: "validate(list)", doc: "The line a finished run lists."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The site's mail provider."
  def need, do: MishkaAutomation.Template.Mail.need()

  @impl MishkaAutomation.StepType
  @doc "The email it sent."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{to: gettext("Send to"), subject: gettext("Subject"), body: gettext("Text")}

  @impl MishkaAutomation.StepType
  @doc "Its Setup picks who gets it from the site's people (`MishkaAutomation.Builder.EmailSetup`)."
  def setup_form, do: MishkaAutomation.Builder.EmailSetup

  @impl MishkaAutomation.StepType
  @doc "Its `to` names a person, a role of a project, who started the run, or an address."
  def check_settings(%{to: to}) do
    case Recipients.refused(to) do
      nil -> :ok
      sentence -> {:error, sentence}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the email, filled from the run."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context), do: filled(settings, context[:data] || %{}, context)

  @impl MishkaAutomation.StepType
  @doc "An output like a real one."
  @spec sample(struct(), map()) :: map()
  def sample(settings, context),
    do: settings |> filled(context[:data] || %{}, context) |> Map.take(["to", "subject"])

  @impl MishkaAutomation.StepType
  @doc """
  The email as the card a person lets the step run on says it: whom it goes to, its subject and its
  text, filled from the run, a secret hidden.
  """
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What it sends")
    email = filled(settings, Lines.received(data), context)

    said = [
      {gettext("To"), email["to"]},
      {gettext("Subject"), email["subject"]},
      {gettext("Text"), email["body"]}
    ]

    %{
      prompt: plain("default", gettext_noop("An email to {$to}"), to: Handed.clean(email["to"])),
      body: said |> Handed.lines(place) |> Enum.join("\n"),
      look: Handed.listed(said, place),
      handed:
        settings
        |> written(data)
        |> Map.put("to", settings |> found(data, context) |> addresses())
        |> Handed.seal()
    }
  end

  @impl MishkaAutomation.StepType
  @doc "Whether the email could go out: somebody to write to, a subject and a text, filled from the run."
  @spec dry_check(struct(), map()) :: MishkaAutomation.StepType.DryCheck.answer()
  def dry_check(settings, context) do
    data = context[:data] || %{}
    found = found(settings, data, context)
    wrong = Enum.find(found.recipients, &(not Recipients.address?(&1.address)))
    email = written(settings, data)

    cond do
      wrong ->
        {:refuses,
         plain("default", gettext_noop("\"{$to}\" is no email address."), to: wrong.address)}

      sentence = refused(found) ->
        {:refuses, sentence}

      String.trim(email["subject"]) == "" ->
        {:refuses, gettext("The email would have no subject.")}

      String.trim(email["body"]) == "" ->
        {:refuses, gettext("The email would have no text.")}

      true ->
        {:accepts, gettext("The email has an address, a subject and a text.")}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "The site's own people, when its `to` names nobody by an address."
  def reaches(settings),
    do: if(Recipients.own_people?(settings["to"]), do: :own_people, else: :anyone)

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    found = found(settings, data, context)

    case refused(found) do
      nil ->
        email =
          settings
          |> written(data)
          |> Map.put("actor_id", actor_id(context[:actor]))
          |> with_line(marks(settings, context))

        {:ok,
         %{
           outcome: "sent",
           output: %{
             "to" => together(found),
             "subject" => email["subject"],
             "made" =>
               Enum.map(found.recipients, &line(:waiting, &1.address, Recipients.shown(&1))) ++
                 left_out(found)
           },
           effects: Enum.map(found.recipients, &%{payload: Map.put(email, "to", &1.address)})
         }}

      message ->
        {:error, %{message: message, retryable: false}}
    end
  end

  defp refused(%{recipients: [], left_out: 0}),
    do: gettext("There is no address to send the email to.")

  defp refused(%{recipients: [], staff_only: true}),
    do:
      gettext(
        "Nobody it names is staff of this site with a confirmed address, and words from outside go only to them. No email was sent."
      )

  defp refused(%{recipients: []}),
    do: gettext("Nobody it names has a confirmed address on this site, so no email was sent.")

  defp refused(%{recipients: recipients}) when length(recipients) > @most,
    do:
      gettext("It names {$count} people, and one step writes to {$most} at most.",
        count: length(recipients),
        most: @most
      )

  defp refused(%{recipients: recipients}) do
    if not Enum.all?(recipients, &String.contains?(&1.address, "@")),
      do: gettext("There is no address to send the email to.")
  end

  defp together(%{recipients: recipients}),
    do: Enum.map_join(recipients, ", ", &Recipients.shown/1)

  # Who gets it; with words from outside nobody looked at, only staff.
  defp found(settings, data, context),
    do: Recipients.find(settings.to, data, context, staff_only?(settings, context))

  defp staff_only?(settings, context),
    do: %{"to" => settings.to} |> reaches() |> Floor.to_staff(context) != []

  # The words from outside in an email to the site's own people.
  defp marks(settings, context) do
    case reaches(%{"to" => settings.to}) do
      :own_people -> Floor.of_origin(context[:origin])
      :anyone -> []
    end
  end

  defp with_line(email, []), do: email
  defp with_line(email, marks), do: Map.put(email, "above", Said.mailed(marks))

  defp left_out(%{left_out: 0}), do: []

  defp left_out(%{left_out: count, staff_only: true}),
    do: [
      made(
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 person it names got no email: words from outside go only to staff of this site with a confirmed address}}\n* {{{$count} people it names got no email: words from outside go only to staff of this site with a confirmed address}}"
        ),
        count: count
      )
    ]

  defp left_out(%{left_out: count}),
    do: [
      made(
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 person it names got no email: they have no confirmed address on this site}}\n* {{{$count} people it names got no email: they have no confirmed address on this site}}"
        ),
        count: count
      )
    ]

  defp filled(settings, data, context) do
    to = settings |> found(data, context) |> together()
    settings |> written(data) |> Map.put("to", to)
  end

  # What a card was asked for, by address: in its words a master is only "a master".
  defp addresses(%{recipients: recipients}), do: Enum.map(recipients, & &1.address)

  defp written(settings, data),
    do: %{
      "subject" => Helpers.written(settings.subject, data),
      "body" => Helpers.written(settings.body, data)
    }

  defp actor_id(%{id: id}), do: id
  defp actor_id(_nobody), do: nil

  defp actor(id) when is_binary(id), do: %{id: id}
  defp actor(_nobody), do: nil

  @impl MishkaAutomation.StepType
  @doc """
  Delivers the email a step answered (`MishkaAutomation.Effect`) through the site's provider,
  with the step's key as its `idempotency_key`, about the step's own record, by which the provider's
  answer finds it. A plugin of the core that stopped it is not a failure, and the line says so; a
  site with no ready provider is, and the delivery is tried again.
  """
  @spec deliver(map(), map()) :: :ok | {:error, term()}
  def deliver(payload, %{site_id: site_id, step_run_id: step_run_id, key: key}) do
    body = [payload["above"], payload["body"]] |> Enum.reject(&is_nil/1) |> Enum.join("\n\n")

    site_id
    |> Mail.email(
      to: payload["to"],
      subject: payload["subject"],
      html: Email.paragraphs(body),
      text: body
    )
    |> Mail.deliver(
      site_id: site_id,
      purpose: "automation_step",
      idempotency_key: "automation_step/#{key}",
      about: {StepRun, step_run_id},
      actor: actor(payload["actor_id"])
    )
    |> case do
      {:ok, :suppressed} -> say({:refused, :suppressed}, payload["to"], step_run_id, site_id)
      {:ok, _queued} -> :ok
      {:error, reason} -> {:error, Mail.describe(reason)}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The last try to hand the email over failed: the step's line says that it was not sent, and why."
  @spec undelivered(map(), map(), String.t()) :: :ok
  def undelivered(payload, %{site_id: site_id, step_run_id: step_run_id}, why),
    do: say({:not_sent, why}, payload["to"], step_run_id, site_id)

  @doc """
  What the site's provider answered to the email of a step, from the core's mail events
  (`MishkaAutomation.Hooks.EmailTaken`, `EmailRefused`, `EmailNoProvider`), written as the step's
  line: `:sent`, or `{:refused, reason}` once it will not be tried again. The email is read once by
  its id. One the core did not take, for want of a provider, is left to the outbox, which tries again.
  """
  @spec answered(map(), :sent | {:refused, term()}) :: :ok
  def answered(%{delivery_id: id, site_id: site_id}, answer) do
    about = to_string(StepRun)

    Delivery
    |> Ash.Query.filter(id == ^id and about_resource == ^about and not is_nil(provider))
    |> Ash.Query.select([:about_id, :recipient])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %Delivery{about_id: step_run_id, recipient: to}} ->
        say(answer, to, step_run_id, site_id)

      _another ->
        :ok
    end
  end

  # One read for how the line calls the one it went to, and one write of that line; no write for the
  # email a plugin asked for after a step of another type.
  defp say(answer, address, step_run_id, site_id) do
    step = Ash.Query.filter(StepRun, id == ^step_run_id and type == ^@key)

    with {:ok, %StepRun{output: %{"made" => lines}}} <-
           step |> Ash.Query.select([:output]) |> Ash.read_one(tenant: site_id, authorize?: false),
         %{"who" => who} <- Enum.find(lines, &(&1["of"] == mark(address))) do
      write(step, line(answer, address, who), step_run_id, site_id)
    else
      _no_line -> :ok
    end
  end

  defp write(step, line, step_run_id, site_id) do
    step
    |> Ash.bulk_update(:say_made, %{line: line},
      tenant: site_id,
      authorize?: false,
      context: @engine,
      return_errors?: true,
      notify?: true
    )
    |> case do
      %{status: :success} ->
        :ok

      %{errors: errors} ->
        Logger.warning(
          "[MishkaAutomation] the line of email step #{step_run_id} was not written: #{Raised.kinds(errors)}"
        )
    end
  end

  # Each line holds a mark of its address, which nobody can read back, so the answer to one email
  # writes that line alone and the site never reads a master's address in it.
  defp line(answer, address, who),
    do: answer |> said(who) |> Map.merge(%{"of" => mark(address), "who" => who})

  defp mark(address), do: address |> to_string() |> String.downcase() |> Handed.seal()

  defp said(:waiting, to),
    do: made(gettext_noop("The email to {$to} is waiting to be sent"), to: to)

  defp said(:sent, to), do: made(gettext_noop("An email was sent to {$to}"), to: to)
  defp said({:refused, reason}, to), do: said({:not_sent, Mail.describe(reason)}, to)

  defp said({:not_sent, why}, to),
    do: made(gettext_noop("The email to {$to} was not sent: {$why}"), to: to, why: why)

  defp made(sentence, values), do: "default" |> plain(sentence, values) |> Made.line()
end
