# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.NoticeSettings do
  @moduledoc """
  Registers a switch for every notice Automation sends with the CMS's Settings page through the
  `settings:register` mishka_installer hook, as `MishkaCmsCore.Notify` asks of every extension:

    * `automation:run:failed` and `automation:run:held`, what a workflow's owner hears about its
      runs (`MishkaAutomation.Resources.Notifiers.TellOwner`);
    * `automation:starts:turned_away` and `automation:starts:too_old`, what a workflow's owner
      hears about the starts that wait (`MishkaAutomation.Triggers.Waiting`);
    * `automation:starts:needs`, what a workflow's owner hears once when its starts or a run wait for a
      tool that is off (`MishkaAutomation.Engine.Needs.Notice`);
    * `automation:version:live`, what a workflow's owner and the people who answer its cards hear when a
      new version is published (`MishkaAutomation.Workflow.PublishNotice`);
    * `automation:evals:night`, what the owner of a part or the site's owners hear when an eval suite got
      worse in the night (`MishkaAutomation.Evals.NightNotice`);
    * `automation:card:new`, `automation:card:reminder` and `automation:card:given`, what the
      people who may answer a card hear (`MishkaAutomation.Decisions.Notices`);
    * `automation:level:answered`, what the person who asked a workflow to go up hears when the
      request is approved or refused (`MishkaAutomation.Trust.AnswerNotice`);
    * `automation:level:dropped`, what the person who raised a workflow hears when its checks took a level
      back (`MishkaAutomation.Trust.DropNotice`);
    * `automation:budget:held` and `automation:budget:near`, what whoever set a budget and its
      workflow's owner hear when it is spent or near its line (`MishkaAutomation.Spend.Alert`);
    * `automation:provider:capped`, what those who set up the model providers and the stopped step's
      owner hear when a provider reached its monthly cap (`MishkaAutomation.Spend.Alert`);
    * `automation:model:unsafe`, what those who set up the models hear when one did not pass the
      suite Safety (`MishkaAutomation.Evals.Safety`);
    * `automation:hub:key_ending`, what the maker of an MCP key hears 14 days before it ends
      (`MishkaAutomation.Resources.Changes.HubRemind`);
    * `automation:hub:open_made`, what every master hears when a site opens an MCP to anyone
      (`MishkaAutomation.Resources.Changes.HubMcpOpened`);
    * `automation:tool:changed`, what whoever may change a tool hears when an outside server changed
      one the site let run alone and a live workflow uses it (`MishkaAutomation.Hub.Servers.Alone`);
    * `automation:knowledge:share_answered`, what the person who asked to share a note wider
      hears when it is approved or kept narrow (`MishkaAutomation.Resources.Changes.ShareAnswered`);
    * `automation:knowledge:kept`, what the owner of a note hears when an agent, a workflow or a check
      wanted it to go wider and it stayed theirs (`MishkaAutomation.Knowledge.KeptNotice`);
    * `automation:bot:answered`, what whoever wrote to a bot hears when it answered or could not,
      and `automation:bot:capped`, what a bot's owner hears once a day when it used its wakes
      (`MishkaAutomation.Bots.Wakes`);
    * `automation:channel:linked`, what a person hears when somebody of a chat linked their account
      with a code (`MishkaAutomation.Channels.People`).

  Each is a boolean, on by default, under the **Automation** tab in a **Notifications** group,
  keyed `MishkaCmsCore.Notify.setting_key/1`, with `scope: :both`: a value for every site that a
  site may change for itself. The core's delivery reads it before it puts a notice in anyone's
  bell, and Automation's emails read the same key, so a switch turned off stops both. Writing it
  takes Automation's settings area, the card ones the decision area too and the sharing one the
  knowledge share area, as the card settings
  do (`MishkaAutomation.Hooks.CardSettings`).

  Next to each, a person's own switch under Preferences (`MishkaCmsCore.Notify.user_pref_definition/2`)
  turns their copy off. Somebody who cannot get the notice does not see its switch: what is about a
  workflow is for anybody with a part of Automation, the rest for those of its own part. A card may ask
  anybody (a workflow names people of the site, an extension its own area, and a person's own agent
  asks them), a new version is told to those its cards ask, and anybody may be linked to a chat account,
  so these are for everybody. Registered in `MishkaAutomation.Application`.
  """

  use MishkaInstaller.Event.Hook, event: "settings:register", initial: %{priority: 47}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.{Notify, Settings}

  @runs ["admin:dashboard:automation:settings"]
  @cards ["admin:dashboard:automation:decision", "admin:dashboard:automation:settings"]
  @hub ["admin:dashboard:automation:hub:manage", "admin:dashboard:automation:settings"]
  @bots ["admin:dashboard:automation:bots:write", "admin:dashboard:automation:settings"]
  @channels ["admin:dashboard:automation:channels:write", "admin:dashboard:automation:settings"]
  @share ["admin:dashboard:automation:knowledge:share", "admin:dashboard:automation:settings"]

  # Who may get a notice, so who sees their own switch for it. Everybody is nil.
  @anybody_of_ours [{:under, "admin:dashboard:automation"}]
  @models ["admin:dashboard:automation:settings"]
  @hub_people ["admin:dashboard:automation:hub", {:under, "admin:dashboard:automation:hub"}]
  @knowledge_people [
    "admin:dashboard:automation:knowledge",
    {:under, "admin:dashboard:automation:knowledge"}
  ]
  @bot_people ["admin:dashboard:automation:bots", {:under, "admin:dashboard:automation:bots"}]
  @tool_people [
    "admin:dashboard:automation:library",
    "admin:dashboard:automation:hub:manage",
    "admin:dashboard:automation:settings"
  ]

  @notices [
    %{
      type: "automation:run:failed",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell a workflow's owner when a run fails"),
      description:
        gettext_noop(
          "The owner gets a notice in the bell, and an email when the workflow says so."
        ),
      own: gettext_noop("Runs of my workflows that failed")
    },
    %{
      type: "automation:run:held",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell a workflow's owner when its runs wait their turn"),
      description:
        gettext_noop(
          "Once when the workflow's runs start waiting for a free slot, not for every run that waits."
        ),
      own: gettext_noop("Runs of my workflows that wait their turn")
    },
    %{
      type: "automation:starts:turned_away",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell a workflow's owner when its starts are turned away"),
      description:
        gettext_noop(
          "Once when so many starts wait that new events and calls are turned away, and once when that is over."
        ),
      own: gettext_noop("Starts of my workflows that are turned away")
    },
    %{
      type: "automation:starts:needs",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell a workflow's owner when it waits for a tool"),
      description:
        gettext_noop(
          "Once each time a tool the workflow needs, or something else it can't run without, is off or gone, not for every start that waits. It says who turned it off and why."
        ),
      own: gettext_noop("My workflows that wait for a tool")
    },
    %{
      type: "automation:version:live",
      who: nil,
      permission: @runs,
      label: gettext_noop("Tell people when a new version of a workflow is live"),
      description:
        gettext_noop(
          "The owner and the people who answer its cards, when whoever publishes it says so."
        ),
      own: gettext_noop("New versions of my workflows and of those whose cards I answer")
    },
    %{
      type: "automation:evals:night",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell people when an eval suite got worse in the night"),
      description:
        gettext_noop(
          "Once a night, whom \"When evals run\" on the Evals page names: the owner of the part, the site's owner, or both."
        ),
      own: gettext_noop("Eval suites that got worse in the night")
    },
    %{
      type: "automation:starts:unreadable",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell a workflow's owner when its live version starts nothing"),
      description:
        gettext_noop(
          "Once, when the version that is live can no longer be read: an extension it uses is gone, or an event it starts on hands other fields. Not for every event that comes."
        ),
      own: gettext_noop("My workflows that are live but start nothing")
    },
    %{
      type: "automation:starts:too_old",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell a workflow's owner when its starts waited too long"),
      description:
        gettext_noop("Once a day, when starts waited as long as they may and were not started."),
      own: gettext_noop("Starts of my workflows that waited too long")
    },
    %{
      type: "automation:card:new",
      who: nil,
      permission: @cards,
      label: gettext_noop("Tell people when a decision waits for them"),
      description:
        gettext_noop(
          "Everyone a new card names hears about it, by email too when cards go there."
        ),
      own: gettext_noop("Decisions that wait for me")
    },
    %{
      type: "automation:card:reminder",
      who: nil,
      permission: @cards,
      label: gettext_noop("Remind people of a decision that still waits"),
      description:
        gettext_noop(
          "Sent a few times while a card waits, each later than the one before. Decisions, Reminders and end times, says when and how often."
        ),
      own: gettext_noop("Reminders of decisions that still wait")
    },
    %{
      type: "automation:card:given",
      who: nil,
      permission: @cards,
      label: gettext_noop("Tell a person when a card is given to them"),
      description: gettext_noop("When someone hands a card on, the person it goes to hears."),
      own: gettext_noop("Cards given to me")
    },
    %{
      type: "automation:level:answered",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell the person who asked a workflow to go up how it was answered"),
      description:
        gettext_noop("When a request for the next level is approved or refused, with the reason."),
      own: gettext_noop("Answers to my requests to go up")
    },
    %{
      type: "automation:level:dropped",
      who: @anybody_of_ours,
      permission: @runs,
      label:
        gettext_noop("Tell the person who raised a workflow when its checks took a level back"),
      description:
        gettext_noop("When the checks of its steps held so many runs in a row, with the runs."),
      own: gettext_noop("Workflows I raised that dropped a level")
    },
    %{
      type: "automation:budget:held",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell people when a budget is spent"),
      description:
        gettext_noop(
          "Once a day or month of the budget: whoever set it, and the workflow's owner for a workflow's."
        ),
      own: gettext_noop("Budgets of mine that are spent")
    },
    %{
      type: "automation:budget:near",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell people when a budget is near its limit"),
      description:
        gettext_noop(
          "Once a day or month of the budget, when it reaches its warning line: the same people."
        ),
      own: gettext_noop("Budgets of mine that are near their limit")
    },
    %{
      type: "automation:model:unsafe",
      who: @models,
      permission: @runs,
      label: gettext_noop("Tell people when a model does not pass Safety"),
      description:
        gettext_noop(
          "Once, until it passes again: those who set up the models. It takes no new job, is left out as a job's second model, and stops the publish of a workflow that asks it first."
        ),
      own: gettext_noop("Models that did not pass Safety")
    },
    %{
      type: "automation:provider:capped",
      who: @anybody_of_ours,
      permission: @runs,
      label: gettext_noop("Tell people when a model provider reached its cap"),
      description:
        gettext_noop(
          "Once a month: those who set up the providers, and the owner of the workflow that stopped."
        ),
      own: gettext_noop("Model providers that reached their cap")
    },
    %{
      type: "automation:hub:key_ending",
      who: @hub_people,
      permission: @hub,
      label: gettext_noop("Tell the maker of an MCP key that it ends soon"),
      description: gettext_noop("Once, 14 days before the key ends."),
      own: gettext_noop("My MCP keys that end soon")
    },
    %{
      type: "automation:hub:open_made",
      who: @hub_people,
      permission: @hub,
      label: gettext_noop("Tell the masters when a site makes an MCP anyone can call"),
      description:
        gettext_noop("Once for each MCP opened to anyone, with its site and why, linking it."),
      own: gettext_noop("MCPs a site opened to anyone")
    },
    %{
      type: "automation:tool:changed",
      who: @tool_people,
      permission: @runs,
      label: gettext_noop("Tell people when a tool that ran alone changed"),
      description:
        gettext_noop(
          "Those who may change what a tool does, once for each change of its server, when a live workflow uses it. The tool asks first until somebody chooses again."
        ),
      own: gettext_noop("Outside tools that changed since they were let run alone")
    },
    %{
      type: "automation:knowledge:share_answered",
      who: @knowledge_people,
      permission: @share,
      label: gettext_noop("Tell the person who asked to share a note how it was answered"),
      description:
        gettext_noop(
          "When a request to share a note wider is approved or kept narrow, with the reason."
        ),
      own: gettext_noop("Answers to my requests to share notes")
    },
    %{
      type: "automation:knowledge:kept",
      who: @knowledge_people,
      permission: @share,
      label: gettext_noop("Tell a person when a note of theirs was kept to themselves"),
      description:
        gettext_noop(
          "Once for each note an agent, a workflow or a check wanted to go wider, with the way to ask to share it."
        ),
      own: gettext_noop("Notes of mine that were kept to myself")
    },
    %{
      type: "automation:bot:answered",
      who: @bot_people,
      permission: @bots,
      label: gettext_noop("Tell the person who wrote to a bot that it answered"),
      description:
        gettext_noop("Also when it could not answer. The notice never holds the answer."),
      own: gettext_noop("Answers of the bots I write to")
    },
    %{
      type: "automation:bot:capped",
      who: @bot_people,
      permission: @bots,
      label: gettext_noop("Tell a bot's owner when it used its wakes of the day"),
      description: gettext_noop("Once a day for a bot, however many messages wait for it."),
      own: gettext_noop("Bots of mine that used their wakes of the day")
    },
    %{
      type: "automation:bot:person",
      who: @bot_people,
      permission: @bots,
      label: gettext_noop("Tell the person who answers in a bot's place of each new message"),
      description:
        gettext_noop(
          "Also when a bot has a reply ready that waits to be sent. With nobody named, who answers for the bot is told."
        ),
      own: gettext_noop("Messages that wait for me in a bot's place")
    },
    %{
      type: "automation:bot:slow",
      who: @bot_people,
      permission: @bots,
      label: gettext_noop("Tell the person who wrote to a team on hold that it takes longer"),
      description: gettext_noop("Only for a team whose settings say so."),
      own: gettext_noop("Teams on hold that I write to")
    },
    %{
      type: "automation:channel:linked",
      who: nil,
      permission: @channels,
      label: gettext_noop("Tell a person when a chat account was linked to theirs"),
      description:
        gettext_noop(
          "Whoever is linked acts as them in the chat, so a wrong one is seen at once."
        ),
      own: gettext_noop("Chat accounts linked to mine")
    }
  ]

  @impl true
  def call(%{definitions: definitions} = data),
    do: {:reply, %{data | definitions: definitions ++ definitions()}}

  def call(data), do: {:reply, data}

  @doc "The switches' definitions: one for the site and one for each person, per notice."
  @spec definitions() :: [map()]
  def definitions do
    Enum.flat_map(@notices, fn notice ->
      [
        Settings.define(Notify.setting_key(notice.type), :boolean,
          default: true,
          category: "automation",
          group: gettext_noop("Notifications"),
          scope: :both,
          source: :plugin,
          permission: notice.permission,
          label: notice.label,
          description: notice.description
        ),
        notice.type
        |> Notify.user_pref_definition(notice.own)
        |> Map.put(:permission, notice.who)
      ]
    end)
  end
end
