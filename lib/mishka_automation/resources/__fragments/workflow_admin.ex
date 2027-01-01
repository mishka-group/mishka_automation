# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowAdmin do
  @moduledoc """
  The Workflows page (#28) of `MishkaAutomation.Workflow` as mishka_gervaz declares it: the lane
  table and its Board, and the "New workflow" form.

  ## The table

  It reads with `:lanes` (one site) or `:master_list` (every site, a master on All sites), and the
  archived ones, the table's own archived view, with `:archived` or `:master_archived`. All load what
  a row draws (`MishkaAutomation.Workflow.Page.Lanes.loads/0`). Its two templates are the
  design's Lanes (`MishkaAutomationWeb.Templates.WorkflowLanes`) and Board
  (`MishkaAutomationWeb.Templates.WorkflowBoard`); the Board reads the newest four of each column
  (`per_state`), and a column's "<n> more" reads its next cards in place (`on_load_group`). The
  template switcher's press is handed to the page (`on_template_switch`), which writes the view
  into its address.

  The page owns its address (`MishkaCmsCoreWeb.Live.Admin.UrlNames`): the filters are named as #28
  names its parameters (`q`, `project`, `owner`, `level`, `trigger`, `state`), its `scope` is the
  table's `archive_status`, and `url_sync` only reads. `project` and `owner` are comboboxes that search
  the projects and people the reader sees (`MishkaAutomationWeb.Pickers.seen_projects/2`,
  `seen_people/2`); a pick is handed to the page, which writes it into the address
  (`MishkaAutomationWeb.PageFilters`).
  `state` is a `:tabs` filter whose counts follow the search and the other filters (`Lanes.counts/2`),
  read again after every load and every burst of changes; they are the numbers on the chips, on
  Archived, on the Board's columns and in their "<n> more".

  The page hands the table its order the same way, from `sort` (`Lanes.order/2`): the sortable
  columns are what the page offers, three of them only sorted by and never drawn, and the control is
  `WorkflowChrome`'s. A row heard live is put in its place in the order
  (`WorkflowParts.on_realtime/2`).

  Its rows follow the workflow's own broadcasts, its runs' (`realtime also MishkaAutomation.Run`)
  and a rename of their project (`also MishkaAutomation.Project`, `renamed_project_rows/1`).
  Every row action and bulk action is an event of the page, which asks first where #28 asks
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index`).

  ## The form

  "New workflow" makes a draft through `:create`, or `:master_create` for a master on All sites,
  who picks its site in the Site field whatever number of sites there is, in five tabs: Start, Basics, Trigger, Trust and
  People. Trust ends with "Try it in the sandbox first" (on: the draft's to-do asks for a sandbox
  try before it is published, `MishkaAutomation.Workflow.ToDo.sandbox_first?/1`), and People holds
  "Tell the owner", the workflow's `tell_owner`. A choice that needs a word of explanation (starting empty, starting by hand, the fields
  a picked CMS event hands the run, as the Triggers tab says them) has it in a
  `:neutral` notice under its group, the design's grey info box. The answers that are not the workflow's own fields are arguments of `:create`, which
  writes them into the first draft (`MishkaAutomation.Resources.Changes.StartDraft`).

  The Start tab offers "From a template", picked whenever the form opens, then "Start empty".
  "From a template" shows a template picker, a
  `:select` in `:search` mode over `MishkaAutomationWeb.Pickers.templates/1`, which searches and
  reads a page at a time; picking one is handed to the page (`Pickers.template_picked/2`), which opens
  that template's one-click window on the Templates page. `:create` refuses `start_with` `template`,
  so a form submitted with nothing picked makes no workflow.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.HowOften
  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.FormState
  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Triggers.Words

  @square "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] p-0 text-[#5c5a54] [&>.lbl]:sr-only"
  # The builder is not offered on a phone (`MishkaAutomationWeb.Components.wide_only/0`).
  # Important, as the square's own `flex!` is.
  @square_wide @square <> " max-[640px]:hidden!"
  @square_danger "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] p-0 text-[#c0473d] [&>.lbl]:sr-only"

  mishka_gervaz do
    table do
      identity do
        name :workflows
        route "/admin/dashboard/automation/workflows"
        stream_name :workflows
      end

      source do
        actions do
          read {:master_list, :lanes}
          get {:master_list, :lanes}
          destroy {:master_destroy, :destroy}
        end

        # `WorkflowChrome.view_row/1` draws the switch, and the page keeps the view in its address.
        archive do
          visible false
          read_action {:master_archived, :archived}
          get_action {:master_archived, :archived}
          restore_action {:master_unarchive, :unarchive}
          destroy_action {:master_destroy, :destroy}
        end
      end

      columns do
        default_sort inserted_at: :desc, id: :desc

        column :name do
          static true
          sortable true
          sort_field [:name_in_order, :id]
          label fn -> dgettext("mishka_gervaz", "Workflow") end

          requires [
            :id,
            :name,
            :state,
            :level,
            :site_id,
            :project_id,
            :owner_id,
            :live_version_id,
            :unpublished,
            :paused_at,
            :paused_reason,
            :archived_at,
            :archived_reason,
            :inserted_at,
            :updated_at
          ]
        end

        column :inserted_at do
          sortable true
          sort_field [:inserted_at, :id]
          visible false
        end

        column :updated_at do
          sortable true
          sort_field [:updated_at, :id]
          visible false
        end

        column :urgency do
          sortable true
          visible false
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns ->
            Lanes.search(query, value, &Design.trigger_kinds_named/1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Search by name, project, owner or trigger…")
            end
          end
        end

        filter :project, :relation do
          source :project_id
          resource MishkaAutomation.Project
          search_field :name
          mode :search
          load &Pickers.seen_projects/2
          apply fn query, value, _assigns -> Ash.Query.filter(query, project_id == ^value) end

          display_field fn project, state ->
            gettext("{$project} · {$count} active",
              project: Pickers.seen_project(project, state),
              count: project.active_workflow_count
            )
          end

          preload do
            always [:active_workflow_count]
            master [:site]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "All projects") end
          end
        end

        filter :owner, :relation do
          source :owner_id
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load &Pickers.seen_people/2
          apply fn query, value, _assigns -> Ash.Query.filter(query, owner_id == ^value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Owner") end
            placeholder fn -> dgettext("mishka_gervaz", "Anyone") end
          end
        end

        filter :level, :select do
          options fn -> Enum.map(1..4, &{Design.level_option(&1), to_string(&1)}) end

          apply fn query, value, _assigns ->
            case Integer.parse(value) do
              {level, ""} when level in 1..4 -> Ash.Query.filter(query, level == ^level)
              _other -> query
            end
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Level") end
            prompt dgettext_noop("mishka_gervaz", "Any level")
          end
        end

        filter :trigger, :select do
          options fn -> Words.filter_options() end

          apply fn query, value, _assigns -> Ash.Query.filter(query, trigger_kind == ^value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Starts from") end
            prompt dgettext_noop("mishka_gervaz", "Any trigger")
          end
        end

        filter :version, :select do
          options fn -> Lanes.version_options() end
          apply fn query, value, _assigns -> Lanes.of_version(query, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Published") end
            prompt dgettext_noop("mishka_gervaz", "All")
          end
        end

        filter :state, :tabs do
          include_all false
          counts &Lanes.counts/2
          options Enum.map(Lanes.states(), &{to_string(&1), to_string(&1)})

          apply fn query, value, _assigns ->
            case Enum.find(Lanes.states(), &(to_string(&1) == value)) do
              nil -> query
              state -> Ash.Query.filter(query, shown_state == ^state)
            end
          end
        end
      end

      row_actions do
        actions_layout do
          inline [:run_now, :builder, :pause, :resume, :archive]
          width "134px"
        end

        action :run_now do
          type :event
          event "run_now"

          visible fn record, state ->
            record.shown_state != :paused and
              WorkflowParts.may?(record, state.current_user, :runner)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Run now") end
            icon "play"
            class @square
          end
        end

        action :builder do
          type :link
          path fn record -> MishkaAutomationWeb.Routes.builder_path(record.id) end

          visible fn record, state ->
            MishkaAutomation.Application.builder?() and
              WorkflowParts.may?(record, state.current_user, :editor)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Open in the builder") end
            icon "edit"
            class @square_wide
          end
        end

        action :pause do
          type :event
          event "pause"

          visible fn record, state ->
            record.state == :active and WorkflowParts.may?(record, state.current_user, :publisher)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Pause") end
            icon "pause"
            class @square
          end
        end

        action :resume do
          type :event
          event "resume"

          visible fn record, state ->
            record.state == :paused and WorkflowParts.may?(record, state.current_user, :publisher)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Turn on again") end
            icon "play"
            class @square
          end
        end

        action :archive do
          type :event
          event "archive"

          visible fn record, state ->
            WorkflowParts.may?(record, state.current_user, :publisher)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Archive") end
            icon "trash"
            class @square_danger
          end
        end
      end

      row do
        selectable true
      end

      bulk_actions do
        action :run_now do
          visible &WorkflowParts.fits_view?(:run_now, &1)
          handler &WorkflowParts.picked(:run_now, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Run now") end
          end
        end

        action :pause do
          visible &WorkflowParts.fits_view?(:pause, &1)
          handler &WorkflowParts.picked(:pause, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Pause") end
          end
        end

        action :resume do
          visible &WorkflowParts.fits_view?(:resume, &1)
          handler &WorkflowParts.picked(:resume, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Turn on") end
          end
        end

        action :lower_level do
          handler &WorkflowParts.picked(:lower_level, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Lower the level") end
          end
        end

        action :move do
          handler &WorkflowParts.picked(:move, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Move to a project") end
          end
        end

        action :budget do
          handler &WorkflowParts.picked(:budget, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Change the budget") end
          end
        end

        action :archive do
          handler &WorkflowParts.picked(:archive, &1, &2)

          ui do
            label fn -> dgettext("mishka_gervaz", "Archive") end
          end
        end
      end

      hooks do
        clear_selection_after_bulk false

        on_load fn query, state ->
          case state.template.name() do
            :workflow_board ->
              Ash.Query.set_argument(
                query,
                :per_state,
                MishkaAutomationWeb.Templates.WorkflowBoard.first()
              )

            _lanes ->
              query
          end
        end

        on_load_group fn query, column, _state ->
          MishkaAutomationWeb.Templates.WorkflowBoard.column_query(query, column)
        end

        on_template_switch &WorkflowParts.view_picked/2

        on_realtime &WorkflowParts.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:workflow"

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also MishkaAutomation.Run do
          prefix "automation:run"
          rows fn notification -> notification.data.workflow_id end
        end

        also MishkaAutomation.Project do
          events ["changed"]
          rows &MishkaAutomation.Resources.Fragments.WorkflowAdmin.renamed_project_rows/1
        end
      end

      pagination do
        type :numbered
        page_size 20
        page_size_options [20, 50]
        max_page_size 50
      end

      url_sync do
        mode :read_only
        params [:filters, :page, :page_size, :template, :archive_status]
        prefix "wf"
      end

      events do
        relation_filter MishkaAutomationWeb.PageFilters
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No workflow matches"), icon: "search"

      error_state message: dgettext_noop("mishka_gervaz", "The workflows could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      data_loader do
        relation MishkaAutomationWeb.PersonFilterSearch
      end

      presentation do
        template MishkaAutomationWeb.Templates.WorkflowLanes
        ui_adapter MishkaAutomationWeb.UIAdapter

        switchable_templates [
          MishkaAutomationWeb.Templates.WorkflowLanes,
          MishkaAutomationWeb.Templates.WorkflowBoard
        ]
      end
    end

    form do
      identity do
        name :new_workflow
      end

      source do
        actions do
          create {:master_create, :create}
          update {:master_save_draft, :save_draft}
          read :read
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :start do
          groups [:start]

          ui do
            label fn -> dgettext("mishka_gervaz", "Start") end
          end
        end

        step :basics do
          groups [:basics]

          ui do
            label fn -> dgettext("mishka_gervaz", "Basics") end
          end
        end

        step :trigger do
          groups [:trigger]

          ui do
            label fn -> dgettext("mishka_gervaz", "Trigger") end
          end
        end

        step :trust do
          groups [:trust]

          ui do
            label fn -> dgettext("mishka_gervaz", "Trust") end
          end
        end

        step :people do
          groups [:people]

          ui do
            label fn -> dgettext("mishka_gervaz", "People") end
          end
        end

        notice :start_empty do
          position {:after_group, :start}
          type :neutral

          content fn ->
            dgettext(
              "mishka_gervaz",
              "You get an empty canvas with the trigger you choose here. Add steps by dragging them from the library."
            )
          end

          show_when fn state -> FormState.value(state, :start_with, "template") == "empty" end
        end

        notice :nobody_drafts do
          position {:after_group, :start}
          type :warning
          render &WorkflowParts.nobody_drafts/1
          show_when &WorkflowParts.nobody_drafts?/1
        end

        notice :every_template do
          position {:after_group, :start}
          type :neutral
          render &WorkflowParts.every_template/1
          show_when fn state -> FormState.value(state, :start_with, "template") == "template" end
        end

        notice :no_project do
          position {:after_group, :basics}
          type :warning

          content &MishkaAutomation.Project.Own.no_role/0

          show_when &WorkflowParts.no_project?/1
        end

        notice :by_hand do
          position {:after_group, :trigger}
          type :neutral

          content fn ->
            dgettext("mishka_gervaz", "It runs only when someone presses Run now, in the admin.")
          end

          show_when fn state ->
            FormState.value(state, :trigger_type, "manual") == "manual" and
              FormState.value(state, :start_with, "template") != "describe"
          end
        end

        notice :described_start do
          position {:after_group, :trigger}
          type :neutral

          content fn ->
            dgettext(
              "mishka_gervaz",
              "Leave it as it is: the assistant sets what starts the workflow from your words."
            )
          end

          show_when fn state -> FormState.value(state, :start_with, "template") == "describe" end
        end

        notice :next_starts do
          position {:after_group, :trigger}
          type :neutral
          content &HowOften.note(HowOften.chosen(&1, "day"), FormState.site_id(&1))
          show_when fn state -> FormState.value(state, :trigger_type, "manual") == "schedule" end
        end

        notice :event_fields do
          position {:after_group, :trigger}
          type :neutral
          content &MishkaAutomation.Triggers.TriggerForm.event_fields/1
          show_when &MishkaAutomation.Triggers.TriggerForm.event_fields?(&1, :trigger_type)
        end
      end

      groups do
        group :start do
          fields [:start_with, :wish, :template, :recent_template]
        end

        group :basics do
          fields [:site_id, :name, :description, :project_id, :new_project]

          ui do
            columns 2
          end
        end

        group :trigger do
          fields [
            :trigger_type,
            :how_often,
            :weekday,
            :at,
            :timezone,
            :cron,
            :event,
            :verify,
            :channel,
            :signal
          ]

          ui do
            columns 2
          end
        end

        group :trust do
          fields [:level, :sandbox_first]
        end

        group :people do
          fields [:owner_id, :tell_owner, :answered_by, :card_wait, :card_then]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :start_with, :choice_cards do
          virtual true
          default "template"

          options &WorkflowParts.start_options/1
          marks_dirty false

          ui do
            label fn -> dgettext("mishka_gervaz", "How do you want to start?") end
          end
        end

        field :wish, :textarea do
          virtual true
          required true
          max_length 1_000
          visible fn state -> FormState.value(state, :start_with, "template") == "describe" end

          ui do
            rows 4
            label fn -> dgettext("mishka_gervaz", "What should it do?") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "When a customer writes that a parcel is late, look up the order, answer with the tracking link, and ask me before any refund."
              )
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One or two sentences are enough. The assistant asks back if something is unclear. What its model costs counts in the month's spend."
              )
            end
          end
        end

        field :template, :select do
          virtual true
          mode :search
          page_size 15
          options &Pickers.templates/1
          visible fn state -> FormState.value(state, :start_with, "template") == "template" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Template") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the templates by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No template matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Picking one opens its window on the Templates page, where you name the workflow and it is made."
              )
            end
          end
        end

        field :recent_template, MishkaAutomationWeb.FieldTypes.TemplateCards do
          virtual true
          visible fn state -> FormState.value(state, :start_with, "template") == "template" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Templates") end
          end
        end

        field :name, :text do
          required true
          max_length 60

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Answer late parcel questions") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Shown in lists, on cards and in the activity log. At most 60 characters."
              )
            end
          end
        end

        field :description, :textarea do
          virtual true
          max_length 200

          ui do
            span 2
            rows 2
            label fn -> dgettext("mishka_gervaz", "What it does, in one sentence") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Answers a customer who asks where a parcel is.")
            end
          end
        end

        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          required true
          restricted true
          show_on :create

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :project_id, :relation do
          required true
          resource MishkaAutomation.Project
          display_field &Pickers.project_label/2
          search_field :name
          mode :search
          load_action :pick
          depends_on :site_id
          load &Pickers.projects/2
          visible &WorkflowParts.picks_project?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of yours matches") end

            description fn ->
              dgettext("mishka_gervaz", "The project decides who may see, run and change it.")
            end
          end
        end

        field :new_project, :text do
          virtual true
          required true
          max_length 60
          visible &WorkflowParts.new_project?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Create a project") end
            placeholder fn -> dgettext("mishka_gervaz", "General") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "You have no project here yet. It is made with the workflow, and you are its first publisher."
              )
            end
          end
        end

        field :trigger_type, :choice_cards do
          virtual true
          default "manual"
          options &WorkflowParts.trigger_options/0
          marks_dirty false

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What starts it?") end
          end
        end

        field :how_often, :select do
          virtual true
          default "day"
          options &WorkflowParts.how_often_options/0
          visible fn state -> FormState.value(state, :trigger_type, "manual") == "schedule" end
          marks_dirty false

          ui do
            label fn -> dgettext("mishka_gervaz", "How often") end
          end
        end

        field :weekday, :select do
          virtual true
          default "1"
          options &HowOften.weekdays/0
          visible &WorkflowParts.scheduled?(&1, ["week"])

          ui do
            label fn -> dgettext("mishka_gervaz", "On") end
          end
        end

        field :at, :select do
          virtual true
          default "02:00"
          mode :search
          options &HowOften.times/0
          visible &WorkflowParts.scheduled?(&1, ["day", "week"])

          ui do
            label fn -> dgettext("mishka_gervaz", "At") end
          end
        end

        field :timezone, :select do
          virtual true
          mode :search
          default "site"
          options &SiteClock.options(FormState.site_id(&1))
          visible fn state -> FormState.value(state, :trigger_type, "manual") == "schedule" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Time zone") end
          end
        end

        field :cron, :text do
          virtual true
          default "0 2 * * *"

          visible fn state ->
            FormState.value(state, :trigger_type, "manual") == "schedule" and
              FormState.value(state, :how_often, "day") == "cron"
          end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Cron line") end
            placeholder "0 9 * * 1"
          end
        end

        field :event, :select do
          virtual true
          mode :search
          page_size 20
          options &Pickers.events/1
          visible fn state -> FormState.value(state, :trigger_type, "manual") == "event" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Which event") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the events by name or key") end
            empty_text fn -> dgettext("mishka_gervaz", "No event matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every event the CMS and this site's extensions fire."
              )
            end
          end
        end

        field :verify, :select do
          virtual true
          default "hmac_sha256"
          options &WorkflowParts.verify_options/0
          visible fn state -> FormState.value(state, :trigger_type, "manual") == "webhook" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How we know the call is real") end
          end
        end

        field :channel, :select do
          virtual true
          mode :search
          page_size 20
          options &MishkaAutomationWeb.Pickers.chat_places/1
          visible fn state -> FormState.value(state, :trigger_type, "manual") == "chat" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Where it listens") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Search the rooms of this site's chats")
            end

            empty_text fn ->
              dgettext("mishka_gervaz", "No room of a chat: connect an account on Bots first")
            end
          end
        end

        field :signal, :text do
          virtual true
          visible fn state -> FormState.value(state, :trigger_type, "manual") == "signal" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Signal") end
            placeholder "issue.labeled"
          end
        end

        field :level, :segmented do
          default "1"
          options &WorkflowParts.new_level_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "How much may it do alone?") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A new workflow starts at level 1 or 2. It can ask for more after enough runs finish well."
              )
            end
          end
        end

        field :sandbox_first, :toggle do
          virtual true
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "Try it in the sandbox first") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Before it is published, one run uses real input, and every outside action is only written down, not done."
              )
            end
          end
        end

        field :owner_id, :relation do
          virtual true
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          depends_on :site_id
          load &Pickers.people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who owns it") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "The owner hears about failures and may change it.")
            end
          end
        end

        field :tell_owner, :select do
          default "admin"
          options &MishkaAutomation.Workflow.Page.SettingsForm.tell_owner_choices/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Tell the owner") end
            description fn -> dgettext("mishka_gervaz", "About failures and held runs.") end
          end
        end

        field :answered_by, :relation do
          virtual true
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.answerer_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          depends_on :site_id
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

            description fn ->
              dgettext("mishka_gervaz", "Any one of them can answer. The first answer counts.")
            end
          end
        end

        field :card_wait, :select do
          virtual true
          default ""
          options &WorkflowParts.card_wait_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "A card waits for at most") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "After that the step does what it is set to do for no answer."
              )
            end
          end
        end

        field :card_then, :select do
          virtual true
          default "stop"
          options &WorkflowParts.card_then_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Then") end
          end
        end
      end

      hooks do
        on_validate &Pickers.picked/2
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Create the draft") end
          loading_label fn -> dgettext("mishka_gervaz", "Creating…") end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      # A tab of the window opens when the server answers, so a typed name is one change, not one a letter.
      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  calculations do
    calculate :name_in_order, :string, expr(string_downcase(name)) do
      description "Its name as the list's \"Name, A to Z\" sorts it: small and capital letters together, whatever the database's own order is."
    end
  end

  @doc """
  The workflows of a project that was renamed, whose rows draw its name: one read of their ids,
  for the table's `also MishkaAutomation.Project`. Nil for any other change of a project, so a
  project made, deleted or changed in another way reads nothing.
  """
  @spec renamed_project_rows(Ash.Notifier.Notification.t()) :: [String.t()] | nil
  def renamed_project_rows(%{
        action: %{type: :update},
        data: %{id: id, site_id: site_id, name: name},
        changeset: %{data: %{name: before}}
      })
      when name != before do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(project_id == ^id)
    |> Ash.Query.select([:id])
    |> Ash.read(tenant: site_id, authorize?: false)
    |> case do
      {:ok, workflows} -> Enum.map(workflows, & &1.id)
      {:error, _error} -> nil
    end
  end

  def renamed_project_rows(_notification), do: nil
end
