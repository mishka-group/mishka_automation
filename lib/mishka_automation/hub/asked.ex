# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Asked do
  @most_told 30

  @moduledoc """
  What an agent's decision card says to a person who is not technical: one plain sentence first,
  who asks, and the record it is about with a link to its editor.

  `MishkaAutomation.Hub.Call` writes it into the card's `decision` when the card opens:

    * `"about"`: `%{"id", "section", "status", "title", "link"}` (`about/2`), the record the call
      names. `section` is the builder's section (`page`, `layout`, `error-page`, `component`) or
      an editor kind's key; `title` its name, in one read; `link` its editor's address, asked from
      whoever draws that editor through `runtime:document:editor_url`
      (`MishkaCmsCore.Runtime.Authoring.Section.editor_url/3`, which the builder answers), so no
      address of the builder's is written here. Automation's own workflow kind opens its own
      builder. Nil for a call that names no record;
    * `"what"`: the name the call gives its change (its `label` or `name` argument, `what/1`);
    * `"app"` and `"via"`: the app the agent said it is (`MishkaAutomation.Hub.ClientApp`) and
      whether it came with a key (`"key"`) or a browser sign-in (`"agent"`);
    * `"title"`: `named/2`, the sentence with the record's title, "“Claude Code” wants to change the
      page “Home”: “Add hero”".

  What an agent calls itself is its own word, so a sentence says it in quotes and short
  (#{@most_told} letters), and names what the agent came with where one line is all there is.

  The builder's editor shows `here/1` instead, "“Claude Code” wants to change this draft", since the
  person is on that record already. `who/1` is the line under it, there and on every page that draws
  the card (`MishkaAutomationWeb.Decisions.Asker`), "Claude Code · key claude-code-builder-9f71": the
  title says what the agent calls itself, the line what it came with. A notice says both in one
  sentence, the key first (`told/1`).

  The verb is the last word of the tool's name (`builder:document:read` reads, `:apply` changes,
  `:undo` undoes, `:create` makes, `:check` checks, `:delete` deletes); any other tool, or one that
  names no record, "wants to use" its name, as the Library says it (`MishkaAutomation.Tools.name_of/1`);
  its id stands in the card's question under the title.
  """

  import MishkaCmsCore.Localized, only: [plain: 3]
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Handed
  alias MishkaCmsCore.Runtime.Authoring.Section

  @workflow "automation.workflow"
  @drafts ["page", "layout", "error-page"]
  @most_own 80

  @doc """
  The record a call's arguments name (under `"input"` or at the top level), as the moduledoc
  says; nil when they name none. `record` is what the door already read of it
  (`MishkaAutomation.Hub.DryRun.writes/4`): its name is the title, with no read; else one read as the
  caller, `opts`'s `:actor` in its `:tenant`, so the card names no record its agent may not read.
  """
  @spec about(map(), keyword(), map() | nil) :: map() | nil
  def about(args, opts, record \\ nil)

  def about(args, opts, record) when is_map(args) do
    args
    |> own()
    |> named_record()
    |> Kernel.||(named_record(args))
    |> case do
      nil ->
        nil

      {id, section, status} ->
        described({id, section || section_of(record), status}, opts, record)
    end
  end

  def about(_args, _opts, _record), do: nil

  defp section_of(%{resource: MishkaAutomation.Workflow}), do: @workflow
  defp section_of(_record), do: nil

  @doc """
  What `tool` does, for the person who decides: the first sentence of its summary, with no field's
  name in brackets. What follows tells an agent which inputs to send. Of an outside server's tool it is
  all the server says, as its words, since nobody here chose what comes first.
  """
  @spec does(map()) :: String.t()
  def does(%{server_id: id, summary: summary})
      when is_binary(id) and is_binary(summary) and summary != "",
      do: Handed.clean(summary)

  def does(%{summary: summary}) when is_binary(summary) and summary != "" do
    summary
    |> String.split(~r/[.!?]\s/, parts: 2)
    |> hd()
    |> String.replace(~r/ \([^()]*_[^()]*\)/u, "")
  end

  def does(%{name: name}), do: name

  @doc "What a yes to an outside server's `tool` holds to: its server's address, its words and what it takes."
  @spec mark(map()) :: String.t()
  def mark(%{claim: %{place: place, listed: listed}}), do: Handed.seal([place, listed])

  @doc "`mark/1` as the marks a card is held to (`MishkaAutomation.Tools.Handed.seal/2`)."
  @spec marks(map()) :: %{String.t() => String.t()}
  def marks(tool), do: %{"tool" => mark(tool)}

  @doc "The mark of a card about several outside servers' tools, from each one's `{name, mark/1}`; nil for none."
  @spec seal([{String.t(), String.t()}]) :: String.t() | nil
  def seal([]), do: nil
  def seal(marks), do: marks |> Enum.map(&Tuple.to_list/1) |> Enum.sort() |> Handed.seal()

  @doc "The name a call gives its change: its `label`, else its `name` argument; nil for none."
  @spec what(map()) :: String.t() | nil
  def what(args) when is_map(args) do
    own = own(args)

    [own["label"], own["name"]]
    |> Enum.find(&(is_binary(&1) and String.trim(&1) != ""))
    |> case do
      nil -> nil
      what -> what |> Handed.clean() |> String.slice(0, 120)
    end
  end

  def what(_args), do: nil

  @doc """
  The sentence a card opens with, written in the site's default language, with the record's
  title: "“Claude Code” wants to read the page “Home”".
  """
  @spec named(String.t(), map()) :: String.t()
  def named(tool, decision) do
    target = decision |> Map.get("about") |> target_named()
    decision |> agent_label() |> sentence(tool, target) |> with_what(decision["what"])
  end

  @doc "`named/2` as a card's title keeps it: 160 letters at most."
  @spec title(String.t(), map()) :: String.t()
  def title(tool, decision), do: tool |> named(decision) |> String.slice(0, 160)

  @doc """
  The title of a card for whoever may not open its record: `title/2` with the kind of the record in
  place of its name, and without the name the call gives its change, "An agent wants to change a
  page". It names no agent: what an agent calls itself proves nothing, and who may only know of the
  card does not read which key asked. Made of the card's `decision` as it stands, so a card of any age
  has one.
  """
  @spec title_for_anyone(map() | nil) :: String.t()
  def title_for_anyone(%{"own" => true, "own_of" => "" <> person, "tool" => tool}),
    do: plain("default", own_sentence(tool), person: person_within(person))

  def title_for_anyone(%{"tool" => "" <> tool} = decision),
    do: title(tool, %{"tool" => tool, "about" => kind_only(decision["about"])})

  def title_for_anyone(_decision),
    do: plain("default", gettext_noop("An agent asks to use a tool"), [])

  # "A master" (`MishkaAutomation.People.kept/1`) is no name, so it is written as a word of the sentence.
  defp person_within(person) do
    case person in ["A master", MishkaAutomation.People.a_master()] do
      true -> plain("default", gettext_noop("a master"), [])
      false -> person
    end
  end

  defp own_sentence("knowledge.save"),
    do: gettext_noop("An agent wants to keep a note in {$person}'s own notebook")

  defp own_sentence("automation:knowledge_note:" <> _step),
    do: gettext_noop("An agent wants to change a note in {$person}'s own notebook")

  defp own_sentence(_tool),
    do: gettext_noop("An agent wants to change {$person}'s own notebook")

  @doc "The kind of the record a card is `about`, with nothing that says which one."
  @spec kind_only(map() | nil) :: map() | nil
  def kind_only(%{"section" => section}), do: %{"section" => section}
  def kind_only(_no_record), do: nil

  @doc """
  The sentence a card opens with in the editor open on its record, in the person's language:
  "“Claude Code” wants to change this draft: “Add hero”".
  """
  @spec here(map()) :: String.t()
  def here(%{"tool" => tool} = decision) when is_binary(tool) do
    target = target_here(decision["about"], verb(tool))

    decision
    |> agent_label()
    |> said(tool, target)
    |> with_what(decision["what"])
  end

  def here(_decision), do: gettext("An agent asks to use a tool as you.")

  @doc """
  Who asks, as a person reads it: "Claude Code · key claude-code-builder-9f71" for a key whose
  agent said its app, the key's name alone when it did not, "Claude Code · sign-in" for a browser
  sign-in, by the name its agent registered; nil when the card names no agent.
  """
  @spec who(map()) :: String.t() | nil
  def who(decision), do: decision |> asker() |> joined()

  defp joined(nil), do: nil
  defp joined(%{app: nil, client: client}), do: client
  defp joined(%{app: app, client: client}), do: app <> " · " <> client

  @doc """
  The two parts of `who/1`: `app`, what the agent says it is, nil when it said nothing, and
  `client`, what it came with. An agent's own words are as `own_name/1` says them, so none can write
  the part after it; a key's name is the site's.
  """
  @spec asker(map()) :: %{app: String.t() | nil, client: String.t()} | nil
  def asker(%{"via" => "key", "agent" => "" <> name} = decision) do
    case own_name(decision["app"]) do
      nil -> %{app: nil, client: gettext("Key {$name}", name: name)}
      app -> %{app: app, client: gettext("key {$name}", name: name)}
    end
  end

  def asker(%{"via" => "agent"} = decision) do
    case own_name(decision["agent"]) || own_name(decision["app"]) do
      nil -> %{app: nil, client: gettext("Sign-in")}
      name -> %{app: name, client: gettext("sign-in")}
    end
  end

  def asker(%{} = decision) do
    case own_name(decision["agent"]) || own_name(decision["app"]) do
      nil -> nil
      name -> %{app: nil, client: name}
    end
  end

  @doc """
  The name an agent gives itself, as the line under a card says it: one line, #{@most_own} letters at
  most with "…" when it was longer, no "·", so nothing in it passes for the key beside it; nil for none:
  "Claude Code · key prices" reads "Claude Code key prices".
  """
  @spec own_name(term(), pos_integer()) :: String.t() | nil
  def own_name(name, most \\ @most_own)

  def own_name("" <> name, most) do
    own = name |> String.replace("·", " ") |> Handed.clean() |> String.replace(~r/ {2,}/, " ")

    cond do
      own == "" -> nil
      String.length(own) > most -> (own |> String.slice(0, most - 1) |> String.trim()) <> "…"
      true -> own
    end
  end

  def own_name(_none, _most), do: nil

  defp agent_label(decision), do: decision |> own_words() |> quoted()

  # A name of its own in a sentence of the hub's: short, in quotes, and with none inside that ends them.
  defp quoted("" <> name) do
    with "" <> own <- name |> String.replace(~r/["“”„«»]/u, " ") |> own_name(@most_told),
         do: "“" <> own <> "”"
  end

  defp quoted(_none), do: nil

  # What the title calls the agent, as the agent wrote it.
  defp own_words(%{"app" => "" <> app}) when app != "", do: app
  defp own_words(%{"via" => "agent", "agent" => "" <> name}), do: name
  defp own_words(_decision), do: nil

  @doc """
  The sentence of a card's notice, `named/2` with what the agent came with in front, since the bell
  shows only how it begins and what an agent calls itself may be long: "Key prices (“Claude Code”) wants
  to use “Create a post”", "Key prices wants to …" for a key whose agent named no app, "Sign-in
  (“My helper”) wants to …".
  """
  @spec told(map()) :: String.t()
  def told(%{"tool" => "" <> tool} = decision) do
    target = decision["about"] |> target_named()
    decision |> came_as() |> sentence(tool, target) |> with_what(decision["what"])
  end

  @doc """
  What an agent came with and what it calls itself, as `told/1` begins and as a note it kept says who
  kept it, in the site's default language: "Key prices (“Claude Code”)", "Key prices"; nil when
  nothing names it.
  """
  @spec came_as(map()) :: String.t() | nil
  def came_as(%{"via" => "key", "agent" => "" <> key} = decision) do
    "default"
    |> plain(gettext_noop("Key {$name}"), name: key)
    |> calling_itself(quoted(decision["app"]))
  end

  def came_as(%{"via" => "agent"} = decision) do
    "default"
    |> plain(gettext_noop("Sign-in"), [])
    |> calling_itself(quoted(decision["agent"]) || quoted(decision["app"]))
  end

  # A runner's agent, by the name of its client.
  def came_as(%{"agent" => same, "app" => same}), do: own_name(same)

  def came_as(decision) do
    case {own_name(decision["agent"]), quoted(decision["app"])} do
      {nil, app} -> app
      {client, app} -> calling_itself(client, app)
    end
  end

  defp calling_itself(came_with, nil), do: came_with
  defp calling_itself(came_with, own), do: came_with <> " (" <> own <> ")"

  @doc """
  The `title` a card keeps, with the agent's name as a title says it now: a card from before titles
  did so is worded again from its `decision`, any other is as it stands. No query.
  """
  @spec titled(String.t(), map()) :: String.t()
  def titled(title, %{"card_class" => "hub", "tool" => "" <> tool} = decision) do
    case agent_label(decision) do
      nil -> title
      label -> if String.contains?(title, label), do: title, else: title(tool, decision)
    end
  end

  def titled(title, _decision), do: title

  # The stored sentence, in the site's default language (`plain/3`).
  defp sentence(agent, tool, target),
    do: words(agent, verb(tool), tool, target, &plain("default", &1, &2))

  # The same sentence in the language of the person looking.
  defp said(agent, tool, target),
    do:
      words(
        agent,
        verb(tool),
        tool,
        target,
        &Gettext.dgettext(MishkaCmsCore.Gettext, "default", &1, &2)
      )

  defp words(agent, verb, tool, target, put),
    do: sentence_of(agent, verb, tool |> Tools.name_of() |> Handed.clean(), target, put)

  defp sentence_of(nil, verb, tool, target, put),
    do: sentence_of(put.(gettext_noop("An agent"), []), verb, tool, target, put)

  defp sentence_of(agent, _verb, tool, nil, put),
    do: put.(gettext_noop("{$agent} wants to use “{$tool}”"), agent: agent, tool: tool)

  defp sentence_of(agent, verb, tool, target, put) do
    message =
      case verb do
        :read -> gettext_noop("{$agent} wants to read {$target}")
        :change -> gettext_noop("{$agent} wants to change {$target}")
        :undo -> gettext_noop("{$agent} wants to undo a change on {$target}")
        :create -> gettext_noop("{$agent} wants to make something new from {$target}")
        :check -> gettext_noop("{$agent} wants to check {$target}")
        :delete -> gettext_noop("{$agent} wants to delete {$target}")
        :use -> gettext_noop("{$agent} wants to use “{$tool}” on {$target}")
      end

    put.(message, agent: agent, target: target, tool: tool)
  end

  # The agent's own words, in quotes, so none passes for the hub's.
  defp with_what(sentence, "" <> what) when what != "", do: sentence <> ": “" <> what <> "”"
  defp with_what(sentence, _none), do: sentence

  defp verb(tool) do
    case tool |> String.split([":", "."]) |> List.last() do
      "read" -> :read
      word when word in ["apply", "update", "edit", "change"] -> :change
      "undo" -> :undo
      "create" -> :create
      "check" -> :check
      word when word in ["delete", "destroy", "remove"] -> :delete
      _other -> :use
    end
  end

  defp target_here(%{"section" => section}, verb)
       when section in @drafts and verb in [:change, :undo],
       do: gettext("this draft")

  defp target_here(%{"section" => section}, _verb), do: this(section)
  defp target_here(_about, _verb), do: nil

  defp this("page"), do: gettext("this page")
  defp this("layout"), do: gettext("this layout")
  defp this("error-page"), do: gettext("this error page")
  defp this("component"), do: gettext("this component")
  defp this(@workflow), do: gettext("this workflow")
  defp this(_kind), do: gettext("this record")

  defp target_named(%{"section" => section, "title" => "" <> title}),
    do: the(section, title)

  defp target_named(%{"section" => section}), do: a(section)
  defp target_named(_none), do: nil

  defp the("page", title), do: plain("default", gettext_noop("the page “{$title}”"), title: title)

  defp the("layout", title),
    do: plain("default", gettext_noop("the layout “{$title}”"), title: title)

  defp the("error-page", title),
    do: plain("default", gettext_noop("the error page “{$title}”"), title: title)

  defp the("component", title),
    do: plain("default", gettext_noop("the component “{$title}”"), title: title)

  defp the(@workflow, title),
    do: plain("default", gettext_noop("the workflow “{$title}”"), title: title)

  defp the(_kind, title), do: plain("default", gettext_noop("“{$title}”"), title: title)

  defp a("page"), do: plain("default", gettext_noop("a page"), [])
  defp a("layout"), do: plain("default", gettext_noop("a layout"), [])
  defp a("error-page"), do: plain("default", gettext_noop("an error page"), [])
  defp a("component"), do: plain("default", gettext_noop("a component"), [])
  defp a(@workflow), do: plain("default", gettext_noop("a workflow"), [])
  defp a(_kind), do: plain("default", gettext_noop("a record"), [])

  defp own(%{"input" => %{} = input}), do: input
  defp own(args), do: args

  # The document tools name `source` and `id`, the template tool `section` and `document_id`, an
  # editor kind's tools `kind` and `id`.
  defp named_record(%{"id" => "" <> id, "source" => "" <> source} = args),
    do: {id, Section.normalize(source), args["status"]}

  defp named_record(%{"document_id" => "" <> id, "section" => "" <> section} = args),
    do: {id, Section.normalize(section), args["status"]}

  defp named_record(%{"id" => "" <> id, "kind" => "" <> kind}), do: {id, kind, nil}
  defp named_record(%{"id" => "" <> id}), do: {id, nil, nil}
  defp named_record(_args), do: nil

  defp described({id, section, status}, opts, record) do
    status = if is_integer(status), do: status, else: nil

    %{
      "id" => id,
      "section" => section,
      "status" => status,
      "title" => (record && record.name) || title(section, id, opts),
      "link" => link(section, id, status)
    }
  end

  defp link(nil, _id, _status), do: nil

  defp link(@workflow, id, _status),
    do: if(uuid?(id), do: MishkaAutomationWeb.Routes.editor_path(id))

  defp link(section, id, status), do: Section.editor_url(section, id, status)

  defp title(@workflow, id, opts), do: name_of(MishkaAutomation.Workflow, id, opts)

  defp title(section, id, opts) when is_binary(section) do
    case Section.known?(section) do
      true -> section |> Section.resource() |> name_of(id, opts)
      false -> nil
    end
  end

  defp title(_section, _id, _opts), do: nil

  defp name_of(resource, id, opts) do
    with true <- uuid?(id),
         {:ok, %{name: "" <> name}} <-
           resource
           |> Ash.Query.filter(id == ^id)
           |> Ash.Query.select([:name])
           |> Ash.read_one(opts) do
      name |> Handed.clean() |> String.slice(0, 120)
    else
      _none -> nil
    end
  end

  defp uuid?(id), do: match?({:ok, _uuid}, Ecto.UUID.cast(id))
end
