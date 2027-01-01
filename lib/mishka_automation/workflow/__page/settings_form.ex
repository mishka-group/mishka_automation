# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.SettingsForm do
  @moduledoc """
  The Settings tab's inline form of One workflow (#56) as mishka_gervaz declares it: the
  workflow's name, its sentence, its project and owner, and how it runs, its run mode among them
  (`run_modes/1`) and the refused calls before its runs are skipped (ADR 0020, empty for the
  site's), whether they wait instead (`while_refused`, ADR 0065), how many of its triggers' starts may wait and for how long. It holds nothing of its
  own: `:save` (`MishkaAutomation.Workflow.Page.SettingsForm.Save`) saves the workflow through
  `:update_settings`, as the person, and says what changed.

  Who answers its cards is the one field kept in the draft that a version freezes
  (`MishkaAutomation.Workflow.Answerers`), so on a live workflow the field and the page's word after
  the save (`next_publish?/2`) say that it holds from the next publish.

  The page opens it with `defaults`: the workflow's id, site (`site_id`) and current values, and
  `run_limits` (the run limit's choices). Project and Owner are search comboboxes that read one
  page at a time (`MishkaAutomationWeb.Pickers`): the site's projects the person may make a
  workflow in, and the people of the workflow's project. A changed project is not saved here: the
  save stops (`before_save`) and the page asks "Move …?" first, then moves it and saves the rest
  (`save/3`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.{InvalidAttribute, StaleRecord}
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Triggers
  alias MishkaAutomation.Workflow.{Answerers, Readable}
  alias MishkaAutomationWeb.{FormState, Pickers}
  alias MishkaAutomationWeb.Workflow.Tabs.Settings, as: Tab
  alias MishkaCmsCore.Localized

  @fields [
    :name,
    :description,
    :owner_id,
    :remind_after_minutes,
    :card_wait_hours,
    :cards_in_chat,
    :tell_owner,
    :max_parallel_runs,
    :step_retries,
    :max_run_seconds,
    :keep_days,
    :refused_before_skip,
    :while_refused,
    :starts_wait_most,
    :starts_wait_hours,
    :starter_permission,
    :run_mode,
    :answered_by
  ]

  mishka_gervaz do
    form do
      identity do
        name :workflow_settings
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :settings do
          fields [
            :opened,
            :name,
            :description,
            :project_id,
            :owner_id,
            :answered_by,
            :remind_after_minutes,
            :card_wait_hours,
            :cards_in_chat,
            :tell_owner,
            :max_parallel_runs,
            :step_retries,
            :max_run_seconds,
            :keep_days,
            :refused_before_skip,
            :while_refused,
            :starts_wait_most,
            :starts_wait_hours,
            :starter_permission,
            :run_mode
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden

        field :workflow_id, :hidden

        field :name, :text do
          required true
          max_length 120

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end

            description fn ->
              dgettext("mishka_gervaz", "Shown in lists, on cards and in the activity log.")
            end
          end
        end

        field :description, :text do
          max_length 200

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What it does") end
            description fn -> dgettext("mishka_gervaz", "One sentence.") end
          end
        end

        field :project_id, :relation do
          resource MishkaAutomation.Project
          display_field &Pickers.project_label/2
          search_field :name
          mode :search
          load_action :pick
          load &Pickers.projects/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of yours matches") end

            description fn ->
              dgettext("mishka_gervaz", "Decides who may see, run and change it.")
            end
          end
        end

        field :owner_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          load &Pickers.members/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Owner") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody of its project matches") end
            description fn -> dgettext("mishka_gervaz", "Hears about failures.") end
          end
        end

        field :answered_by, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.answerer_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          load &Pickers.card_people/2

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Who answers its cards") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Nobody who can open Decisions matches. Give a person access on People first."
              )
            end

            description &__MODULE__.answered_words/1
          end
        end

        field :remind_after_minutes, :select do
          default ""

          options fn state ->
            [
              {dgettext("mishka_gervaz", "The site default, {$time}",
                 time: site_default(site(state), :remind_after_minutes)
               ), ""},
              {dgettext("mishka_gervaz", "15 minutes"), "15"},
              {dgettext("mishka_gervaz", "2 hours"), "120"},
              {dgettext("mishka_gervaz", "Never"), "0"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Remind the people who answer after") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "For the cards of this workflow. The site default is in Decisions."
              )
            end
          end
        end

        field :card_wait_hours, :select do
          default ""

          options fn state ->
            [
              {dgettext("mishka_gervaz", "The site default, {$time}",
                 time: site_default(site(state), :card_wait_hours)
               ), ""},
              {dgettext("mishka_gervaz", "1 hour"), "1"},
              {dgettext("mishka_gervaz", "4 hours"), "4"},
              {dgettext("mishka_gervaz", "24 hours"), "24"},
              {dgettext("mishka_gervaz", "3 days"), "72"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "A card waits for at most") end

            description fn state ->
              with_note(
                dgettext(
                  "mishka_gervaz",
                  "Unless its step sets its own. Then the step does what it is set to do for no answer."
                ),
                card_note(state)
              )
            end
          end
        end

        field :cards_in_chat, :toggle do
          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Send its cards to people's own chats") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Only to people who linked their account, and only while the site sends cards to chats. Turn it off for cards that should not leave the site."
              )
            end
          end
        end

        field :tell_owner, :select do
          options &__MODULE__.tell_owner_choices/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Tell the owner") end
            description fn -> dgettext("mishka_gervaz", "About failures and held runs.") end
          end
        end

        field :max_parallel_runs, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "1, one after another"), "1"},
              {"5", "5"},
              {"20", "20"},
              {"100", "100"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Runs at the same time, at most") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "More runs, from a trigger or started by hand, wait their turn and start by themselves, oldest first. Sandbox runs do not count."
              )
            end
          end
        end

        field :step_retries, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Stop at once"), "0"},
              {dgettext("mishka_gervaz", "Try 2 more times, waiting longer each time"), "2"},
              {dgettext("mishka_gervaz", "Try 5 more times"), "5"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "When a step fails") end

            description fn ->
              dgettext("mishka_gervaz", "Only for steps that are safe to repeat.")
            end
          end
        end

        field :max_run_seconds, :select do
          default ""
          options fn state -> state.defaults[:run_limits] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "A run may take at most") end

            description fn state ->
              with_note(
                dgettext(
                  "mishka_gervaz",
                  "Also set in the builder, beside the trigger: both are the same value."
                ),
                run_note(state)
              )
            end
          end
        end

        field :keep_days, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "30 days"), "30"},
              {dgettext("mishka_gervaz", "90 days"), "90"},
              {dgettext("mishka_gervaz", "1 year"), "365"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Keep run records for") end

            description fn ->
              dgettext("mishka_gervaz", "Inputs, outputs and logs of each step.")
            end
          end
        end

        field :refused_before_skip, :select do
          default ""

          options fn state ->
            [
              {dgettext("mishka_gervaz", "The site default, {$count} in a row",
                 count: site(state)[:refused_before_skip] || 3
               ), ""},
              {dgettext("mishka_gervaz", "1, at the first refusal"), "1"},
              {dgettext("mishka_gervaz", "3 in a row"), "3"},
              {dgettext("mishka_gervaz", "5 in a row"), "5"},
              {dgettext("mishka_gervaz", "10 in a row"), "10"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Refused calls before its runs are skipped") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "When a connection it uses is refused this many times in a row, its triggers' starts are kept as skipped runs until the connection is tested, gets a new secret or is taken again. Runs started by hand still run."
              )
            end
          end
        end

        field :while_refused, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Skip the starts"), "skip"},
              {dgettext("mishka_gervaz", "Keep them waiting"), "wait"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "While a connection is refused") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Skipped starts are kept as skipped runs and never run. Waiting starts go on in order when the connection is taken again, and the two limits below hold for them too."
              )
            end
          end
        end

        field :starts_wait_most, :select do
          default ""
          options &__MODULE__.wait_most_choices/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Starts that may wait") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "When its triggers start more than may run, the rest wait and start in order. Past this number new events and calls are turned away and counted."
              )
            end
          end
        end

        field :starts_wait_hours, :select do
          default ""
          options &__MODULE__.wait_hours_choices/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A start waits at most") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One that waited so long is not started. Its run is kept, so you can start it by hand."
              )
            end
          end
        end

        field :starter_permission, :relation do
          resource MishkaCmsCore.Accounts.Permission
          display_field &MishkaAutomation.Workflow.StarterPermission.label/1
          search_field :name
          value_field :name
          mode :search
          load_action :read
          load &Pickers.held_permissions/2

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Who starts it also needs") end
            placeholder fn -> dgettext("mishka_gervaz", "Nothing more than their role") end
            empty_text fn -> dgettext("mishka_gervaz", "No permission of yours matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One more CMS permission, beside the role in its project, for everyone and everything that starts it. A schedule or an event starts it as its owner, so the owner needs it too. You pick from the permissions you hold."
              )
            end
          end
        end

        field :run_mode, :select do
          options &__MODULE__.run_modes/1
          required true

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How it runs") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Durable keeps a journal of every run and goes on after a restart. In memory runs thousands at once and can answer a webhook with its result, or a CMS event that waits for an answer, but keeps no journal, never waits for a person, and a run in flight is lost if the server stops. It holds from the next publish."
              )
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
        before_save &__MODULE__.before_save/2
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        template MishkaAutomationWeb.Templates.AskedForm
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:workflow_id, :project_id, :opened | @fields]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :workflow_id, :uuid, public?: true
    attribute :name, :string, public?: true, constraints: [max_length: 120]
    attribute :description, :string, public?: true, constraints: [max_length: 200]
    attribute :project_id, :uuid, public?: true
    attribute :owner_id, :uuid, public?: true
    attribute :remind_after_minutes, :integer, public?: true
    attribute :cards_in_chat, :boolean, public?: true
    attribute :card_wait_hours, :integer, public?: true
    attribute :tell_owner, :atom, public?: true, constraints: [one_of: [:admin, :email, :chat]]
    attribute :max_parallel_runs, :integer, public?: true
    attribute :step_retries, :integer, public?: true
    attribute :max_run_seconds, :integer, public?: true
    attribute :keep_days, :integer, public?: true
    attribute :refused_before_skip, :integer, public?: true
    attribute :while_refused, :atom, public?: true, constraints: [one_of: [:skip, :wait]]
    attribute :starts_wait_most, :integer, public?: true
    attribute :starts_wait_hours, :integer, public?: true
    attribute :starter_permission, :string, public?: true
    attribute :run_mode, :atom, public?: true, constraints: [one_of: [:durable, :memory]]

    attribute :answered_by, {:array, :uuid}, public?: true

    attribute :changed, {:array, :atom} do
      public? true
      default []
      description "The fields the save changed."
    end
  end

  @doc """
  The choices of "Starts that may wait": the site's, and those under it, as the site's caps a
  workflow's own (`MishkaAutomation.Triggers.Waiting.limits/1`); a value kept from before the site
  lowered its own stays, so a save changes nothing unseen.
  """
  @spec wait_most_choices(map()) :: [{String.t(), String.t()}]
  def wait_most_choices(state) do
    under_site(
      state,
      :starts_wait_most,
      [100, 1_000, 5_000, 10_000, 50_000],
      &Localized.number/1
    )
  end

  @doc ~s(The choices of "A start waits at most", as `wait_most_choices/1`.)
  @spec wait_hours_choices(map()) :: [{String.t(), String.t()}]
  def wait_hours_choices(state),
    do: under_site(state, :starts_wait_hours, [1, 4, 24, 72, 168], &Tab.duration(&1 * 3600))

  defp under_site(state, field, values, words) do
    site = site(state)[field] || Triggers.Defaults.shipped()[to_string(field)]
    own = number((state.defaults || %{})[field])

    [
      {dgettext("mishka_gervaz", "The site default, {$value}", value: words.(site)), ""}
      | for(
          value <- values,
          value < site or value == own,
          do: {words.(value), to_string(value)}
        )
    ]
  end

  @doc """
  The note under "A run may take at most" when the site's limit ends a run before the one picked
  (a longer time, or "No limit"): `nil` when the pick holds. The pick is the form's, as typed, so
  the note follows a change before it is saved.
  """
  @spec run_note(map()) :: String.t() | nil
  def run_note(state) do
    case {picked(state, :max_run_seconds), site(state)[:site_limit]} do
      {own, limit}
      when is_integer(own) and is_integer(limit) and limit > 0 and (own == 0 or own > limit) ->
        dgettext("mishka_gervaz", "Your site stops runs after {$time}, so runs end then.",
          time: Tab.duration(limit)
        )

      _holds ->
        nil
    end
  end

  @doc """
  The note under "A card waits for at most" when the site counts time waiting for a person and the
  run's limit (`run_note/1`'s, as picked) ends before the card's wait (as picked, else the site's):
  the card ends with its run then. `nil` when the wait holds.
  """
  @spec card_note(map()) :: String.t() | nil
  def card_note(state) do
    site = site(state)
    hours = picked(state, :card_wait_hours) || site[:card_hours]
    own = picked(state, :max_run_seconds)
    limit = Defaults.run_limit(own, %{runs: %{max_seconds: site[:site_limit]}})

    case site[:count_waiting] == true and is_integer(limit) and is_integer(hours) and
           limit < hours * 3600 do
      true ->
        dgettext(
          "mishka_gervaz",
          "Your site counts time waiting for a person, so a card ends when its run's {$time} runs out.",
          time: Tab.duration(limit)
        )

      false ->
        nil
    end
  end

  @doc false
  @spec site(map()) :: map()
  def site(state), do: (state.defaults || %{})[:site] || %{}

  # The form's value of `field` as typed, else what it opened with; empty is nil.
  defp picked(state, field) do
    case state do
      %{form: %Phoenix.HTML.Form{}} -> state |> FormState.value(field, nil) |> number()
      _no_form -> number((state.defaults || %{})[field])
    end
  end

  defp number(value) when is_integer(value), do: value

  defp number(value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} -> number
      _blank -> nil
    end
  end

  defp number(_none), do: nil

  @doc false
  @spec with_note(String.t(), String.t() | nil) :: String.t()
  def with_note(text, nil), do: text
  def with_note(text, note), do: text <> " " <> note

  @doc """
  The site's default in words for the first choice of `field` (`:card_wait_hours` or
  `:remind_after_minutes`), from what the page read for the site (`site` of its `defaults`).
  """
  @spec site_default(map() | nil, atom()) :: String.t()
  def site_default(%{card_hours: hours}, :card_wait_hours) when is_integer(hours),
    do: Tab.duration(hours * 3600)

  def site_default(%{remind_minutes: 0}, :remind_after_minutes),
    do: dgettext("mishka_gervaz", "never")

  def site_default(%{remind_minutes: minutes}, :remind_after_minutes) when is_integer(minutes),
    do: Tab.duration(minutes * 60)

  def site_default(_unread, field),
    do: site_default(MishkaAutomation.Decisions.Settings.defaults() |> site_values(), field)

  defp site_values(cards), do: %{card_hours: cards.ends_after, remind_minutes: cards.remind_after}

  @doc """
  The choices of "Tell the owner", which this form and the builder's Workflow tab
  (`MishkaAutomation.Builder.TellOwner`) offer: in the admin, or in the admin and by email. A chat
  comes once Automation has a chat channel.
  """
  @spec tell_owner_choices() :: [{String.t(), String.t()}]
  def tell_owner_choices,
    do: [
      {dgettext("mishka_gervaz", "In the admin"), "admin"},
      {dgettext("mishka_gervaz", "In the admin and by email"), "email"}
    ]

  @doc """
  The choices of "Tell the owner" in a form opened on a workflow (`tell_owner` in its
  `defaults`): `tell_owner_choices/0`, and "In the admin and in their chat" while the workflow
  keeps `:chat` (set over the API; the bell until chat channels come). A select shows the value it
  holds only among its options, so without it the form would send no choice and every save of
  the workflow's settings would be refused.
  """
  @spec tell_owner_choices(map()) :: [{String.t(), String.t()}]
  def tell_owner_choices(state) do
    case to_string((state.defaults || %{})[:tell_owner]) do
      "chat" ->
        tell_owner_choices() ++
          [{dgettext("mishka_gervaz", "In the admin and in their chat"), "chat"}]

      _offered ->
        tell_owner_choices()
    end
  end

  @doc """
  The choices of "How it runs" (ADR 0017): durable, and in memory while a master has turned memory
  runs on for the site (`memory_on` of the page's `defaults`), or the workflow already runs in
  memory, so a value is never changed unseen; then, on a site whose memory runs a master turned
  off, its choice says it runs durable until they are on again, and any other change still saves.
  """
  @spec run_modes(map()) :: [{String.t(), String.t()}]
  def run_modes(state) do
    defaults = state.defaults || %{}
    durable = {dgettext("mishka_gervaz", "Durable: a journal of every run"), "durable"}

    case {defaults[:memory_on] == true, defaults[:run_mode] == "memory"} do
      {true, _mode} ->
        [
          durable,
          {dgettext("mishka_gervaz", "In memory: fast, no journal, lost on a restart"), "memory"}
        ]

      {false, true} ->
        [
          durable,
          {dgettext(
             "mishka_gervaz",
             "In memory, but memory runs are off for this site: it runs durable until a master turns them on"
           ), "memory"}
        ]

      {false, false} ->
        [durable]
    end
  end

  @doc "The fields `:update_settings` saves, every one but the project."
  @spec fields() :: [atom()]
  def fields, do: @fields

  @doc "What the form calls each of `names` (`fields/0` as strings), in the form's order; any other is left out."
  @spec labels([String.t()]) :: [String.t()]
  def labels(names) do
    for %{name: name, ui: ui} <- MishkaGervaz.ResourceInfo.form_fields(__MODULE__),
        to_string(name) in names,
        do: MishkaGervaz.Helpers.resolve_label(ui.label)
  end

  @doc """
  The form's `before_save`: a changed project is not saved here. It tells the page
  (`{:workflow_settings_move, values}`, the typed values with the comboboxes' picks), which asks
  first, and the save stops. The page's question is all the reader sees: the form draws no error for
  it (`MishkaAutomationWeb.Templates.AskedForm`).
  """
  @spec before_save(map(), map()) :: map() | {:halt, String.t()}
  def before_save(%{"form" => form} = params, state) do
    # A picker with nobody in it posts nothing, so an emptied one says so here.
    form = Map.put_new(form, "answered_by", [])
    values = Map.merge(form, picks(state))
    project = values["project_id"]

    case project not in [nil, ""] and project != state.defaults[:project_id] do
      true ->
        send(self(), {:workflow_settings_move, values})
        {:halt, MishkaAutomationWeb.Templates.AskedForm.asked()}

      false ->
        %{params | "form" => form}
    end
  end

  def before_save(params, _state), do: params

  defp picks(state) do
    for field <- [:project_id, :owner_id],
        value = Map.get(state.field_values || %{}, field),
        value not in [nil, ""],
        into: %{},
        do: {to_string(field), to_string(value)}
  end

  @doc """
  The line under "Who answers its cards": which steps ask these people, the roles the draft names
  beside them (`also` of the page's `defaults`), and, on a live workflow, when it holds.
  """
  @spec answered_words(map()) :: String.t()
  def answered_words(state) do
    defaults = state.defaults || %{}

    [
      dgettext(
        "mishka_gervaz",
        "Steps that name nobody ask these people. A step with its own people keeps them."
      ),
      defaults[:also] && dgettext("mishka_gervaz", "Also asked: {$who}.", who: defaults[:also]),
      Pickers.shut_out(state, :answered_by),
      defaults[:live?] && dgettext("mishka_gervaz", "A change here counts from the next publish.")
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  @doc "Whether a save that `changed` these fields of `workflow` holds in its runs only from the next publish."
  @spec next_publish?(MishkaAutomation.Workflow.t(), [atom()]) :: boolean()
  def next_publish?(%{live_version_id: live}, changed),
    do: live != nil and :answered_by in changed

  @doc """
  Saves `values` (the form's, string keys) on `workflow` through `:update_settings` as `opts`'
  actor, `:master_update_settings` for a master (`MishkaAutomation.Scope`), and answers the fields
  that changed. What somebody else changed since the form opened stays, and a field both changed
  is refused (`MishkaAutomation.Meanwhile`). A draft saved while this ran is read once more, as what
  the builder changed in it is none of this form's fields.
  """
  @spec save(MishkaAutomation.Workflow.t(), map(), keyword()) ::
          {:ok, [atom()]} | {:error, term()}
  def save(workflow, values, opts) do
    values = Map.new(values, fn {key, value} -> {to_string(key), value} end)

    case written(workflow, values, opts[:actor]) do
      {:stale, _error} -> again(workflow.id, values, opts[:actor])
      done -> done
    end
  end

  defp again(id, values, actor) do
    with {:ok, fresh} <- read(id, actor),
         {:stale, _error} <- written(fresh, values, actor),
         do: {:error, meanwhile()}
  end

  defp meanwhile do
    InvalidAttribute.exception(
      field: :base,
      message: gettext("Somebody saved this workflow at the same moment. Save again.")
    )
  end

  @doc false
  @spec read(String.t(), map() | nil) :: {:ok, MishkaAutomation.Workflow.t()} | {:error, term()}
  def read(id, actor),
    do: Ash.get(MishkaAutomation.Workflow, id, action: :read_any, actor: actor)

  defp written(workflow, values, actor) do
    now = kept(workflow)

    typed =
      @fields
      |> Map.new(&{&1, Value.blank(values[to_string(&1)])})
      |> Map.update!(:answered_by, &people(&1, now))
      # A switch that is off is not posted.
      |> Map.update!(:cards_in_chat, &(to_string(&1) == "true"))

    with {:ok, params} <- Meanwhile.mine(values["opened"], typed, now),
         changed = params |> Meanwhile.changed(now) |> Map.keys(),
         {:ok, _saved} <- update(workflow, params, changed, actor) do
      {:ok, changed}
    end
  end

  # In an order of their own, as the draft's are read; a form that did not send them leaves them.
  defp people(nil, %{answered_by: now}), do: now

  defp people(ids, _now),
    do: ids |> List.wrap() |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq() |> Enum.sort()

  defp update(workflow, _params, [], _actor), do: {:ok, workflow}

  defp update(workflow, params, changed, actor) do
    params = if :answered_by in changed, do: params, else: Map.delete(params, :answered_by)

    with {:error, error} <-
           MishkaAutomation.Scope.update(workflow, :update_settings, params, actor),
         do: {if(stale?(error), do: :stale, else: :error), error}
  end

  defp stale?(%{errors: errors}), do: Enum.any?(errors, &is_struct(&1, StaleRecord))
  defp stale?(_error), do: false

  @doc "What `workflow` has for each field the form saves."
  @spec kept(MishkaAutomation.Workflow.t()) :: map()
  def kept(workflow) do
    draft = Readable.of(workflow)

    workflow
    |> Map.take(@fields)
    |> Map.merge(%{
      description: get_in(draft, ["meta", "description"]),
      answered_by: Answerers.people(draft)
    })
  end

  defmodule Save do
    @moduledoc "The settings form's create: it saves the workflow (`MishkaAutomation.Workflow.Page.SettingsForm.save/3`)."
    use Ash.Resource.ManualCreate

    alias MishkaAutomation.Workflow.Page.SettingsForm

    @impl true
    def create(changeset, _opts, context) do
      values =
        Map.new(
          [:opened | SettingsForm.fields()],
          &{&1, Ash.Changeset.get_attribute(changeset, &1)}
        )

      id = Ash.Changeset.get_attribute(changeset, :workflow_id)

      with {:ok, workflow} <- SettingsForm.read(id, context.actor),
           {:ok, changed} <-
             SettingsForm.save(workflow, values, actor: context.actor, tenant: workflow.site_id) do
        {:ok,
         struct(changeset.resource, %{
           id: Ash.UUID.generate(),
           workflow_id: id,
           changed: changed
         })}
      end
    end
  end
end
