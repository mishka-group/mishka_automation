# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.TeamForm do
  @moduledoc """
  "New team" on the Bots page (#38): who it is, its lead and its budget, on three tabs. It writes all of it
  or nothing (`MishkaAutomation.BotTeam`, `:create`). A master on All sites picks the site first.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act
  alias MishkaAutomation.BotTeam
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Pickers

  @told [
    :name,
    :job,
    :owner_id,
    :project_id,
    :level,
    :held_mail,
    :lead_id,
    :lead_name,
    :lead_model_id,
    :cap,
    :warn_at,
    :at_limit,
    :depth,
    :stuck,
    :quiet,
    :members,
    :from
  ]

  mishka_gervaz do
    form do
      identity do
        name :bot_team_new
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :who do
          fields [:site_id, :name, :job, :owner_id, :project_id, :level, :held_mail]

          ui do
            columns 2
          end
        end

        group :leads do
          fields [:lead_id, :lead_name, :lead_model_id, :members, :depth, :stuck, :quiet]

          ui do
            columns 2
          end
        end

        group :money do
          fields [:cap, :warn_at, :at_limit]

          ui do
            columns 2
          end
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :who do
          groups [:who]

          ui do
            label fn -> dgettext("mishka_gervaz", "Who it is") end
          end
        end

        step :leads do
          groups [:leads]

          ui do
            label fn -> dgettext("mishka_gervaz", "Its bots") end
          end
        end

        step :money do
          groups [:money]

          ui do
            label fn -> dgettext("mishka_gervaz", "Its budget") end
          end
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          required true

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 40

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Release desk") end
          end
        end

        field :job, :text do
          required true
          max_length 160

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Its one job") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Answers questions about a release, from the notes.")
            end

            description fn ->
              dgettext("mishka_gervaz", "One job, in a sentence. A new lead takes it as its own.")
            end
          end
        end

        field :owner_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          depends_on :site_id
          load &Pickers.people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who answers for it") end
            placeholder fn -> dgettext("mishka_gervaz", "You") end
            empty_text fn -> dgettext("mishka_gervaz", "No person of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "Hears when its budget is spent. Empty: you.")
            end
          end
        end

        field :project_id, :relation do
          resource MishkaAutomation.Project
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          load &Page.projects/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "The site's first project") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What its bots spend counts in that project's budget too."
              )
            end
          end
        end

        field :level, :select do
          default "2"
          options &Page.level_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "How much it may do alone") end

            description fn ->
              dgettext("mishka_gervaz", "None of its bots works at a higher level.")
            end
          end
        end

        field :held_mail, :select do
          default "keep"
          options &Page.held_mail_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "While it is on hold") end

            description fn ->
              dgettext("mishka_gervaz", "What whoever writes to it hears. The message waits.")
            end
          end
        end

        field :lead_id, :relation do
          resource MishkaAutomation.Bot
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          load &Page.free_bots/2

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "A bot that is there") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a bot") end
            empty_text fn -> dgettext("mishka_gervaz", "No bot without a team matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The lead gets what is written to the team. Pick a bot that is in no team, or name a new one below."
              )
            end
          end
        end

        field :lead_name, :text do
          max_length 40

          ui do
            label fn -> dgettext("mishka_gervaz", "Or a new bot, by its name") end
            placeholder fn -> dgettext("mishka_gervaz", "Release lead") end
          end
        end

        field :lead_model_id, :relation do
          resource MishkaAutomation.Model
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          load &Page.models/2

          ui do
            label fn -> dgettext("mishka_gervaz", "The new bot's model") end
            placeholder fn -> dgettext("mishka_gervaz", "The site's default model") end
            empty_text fn -> dgettext("mishka_gervaz", "No model of this site matches") end
          end
        end

        field :members, :multi_select do
          default []
          options &Page.member_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Members to make now") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Each keeps one narrow role, and you can change it on its page. A bot that is there already joins later, on the page of the team."
              )
            end
          end
        end

        field :depth, :select do
          default "2"
          options &Page.depth_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A handoff may go") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Never in a circle. Deeper costs more and is harder to follow."
              )
            end
          end
        end

        field :stuck, :select do
          default "ask"
          options &Page.stuck_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Three wakes on one item with no answer") end
            description fn -> dgettext("mishka_gervaz", "What the bot does then.") end
          end
        end

        field :quiet, :select do
          default "none"
          options &Page.quiet_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Quiet hours") end

            description fn ->
              dgettext("mishka_gervaz", "Schedules do not wake it then. A person still can.")
            end
          end
        end

        field :cap, :number do
          default 20

          ui do
            label fn -> dgettext("mishka_gervaz", "Budget of a month, in US dollars") end

            description fn ->
              dgettext("mishka_gervaz", "1 to 500. Every call of its bots counts.")
            end
          end
        end

        field :warn_at, :select do
          default "80"
          options &Page.warn_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Warn its owner at") end
          end
        end

        field :at_limit, :select do
          default "ask"
          options &Page.at_limit_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "When it is spent") end
          end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:site_id | @told]
      manual {Act, make: BotTeam, action: :create, params: @told}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :name, :string, allow_nil?: false, public?: true, constraints: [max_length: 40]
    attribute :job, :string, allow_nil?: false, public?: true, constraints: [max_length: 160]
    attribute :owner_id, :uuid, public?: true
    attribute :project_id, :uuid, public?: true
    attribute :level, :integer, public?: true, default: 2

    attribute :held_mail, :atom,
      public?: true,
      default: :keep,
      constraints: [one_of: [:keep, :tell]]

    attribute :lead_id, :uuid, public?: true
    attribute :lead_name, :string, public?: true, constraints: [max_length: 40]
    attribute :lead_model_id, :uuid, public?: true
    attribute :cap, :decimal, public?: true, default: 20
    attribute :warn_at, :integer, public?: true, default: 80

    attribute :at_limit, :atom,
      public?: true,
      default: :ask,
      constraints: [one_of: [:ask, :cheaper]]

    attribute :depth, :integer, public?: true, default: 2
    attribute :stuck, :atom, public?: true, default: :ask, constraints: [one_of: [:ask, :lead]]

    attribute :quiet, :atom,
      public?: true,
      default: :none,
      constraints: [one_of: [:none, :night, :weekend]]

    attribute :members, {:array, :string}, public?: true, default: []
    attribute :from, :string, public?: true
  end
end
