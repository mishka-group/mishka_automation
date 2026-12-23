# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Lua.Docs do
  @moduledoc """
  What `lua_docs` answers (#202, ADR 0029), in the three modes of `ash_lua`'s docs action, all
  from the caller's own surface (`surface/1`), so a caller reads only what it may call:

    * **no argument**, the index (`index/1`): how a script calls a tool, the first namespaces
      under `cms` with how many tools each holds, and the topics;
    * **`name`** (`named/2`): one tool, by its name (`blog:blog_post:read`) or its namespace
      (`cms.blog.blog_post.read`), with its arguments; one namespace (`cms.blog`), with the
      namespaces and tools right under it; or one topic: `filters`, `pagination`, `fields`,
      `include`, `errors`, `sites`;
    * **`search`** (`searched/2`): the best #{20} tools for the words, ranked as `find_tools`
      ranks them (`MishkaAutomation.Hub.Catalog.search/4`).

  A list holds at most #{100} entries and says `"more": true` past them; `search` narrows it.

  ## The surface

  `surface/1` is what a script of the caller may call (`MishkaAutomation.Hub.Lua.tools/1`): the
  tools by name, and the namespaces a script calls them by, a tree under `cms` whose path is the
  name split at each `:` and `.` (`blog:blog_post:read` is `cms.blog.blog_post.read`). A name
  whose path another name already holds, or that would sit under a tool or over a namespace, is
  left out of the tree, the first by name kept: a script still calls it with `hub.call`.

  It is kept per caller (its site, group, key or person, read only or not, the open door or not,
  its MCP's tools, whole sections, leave-outs and rules, and the catalogue's version,
  `MishkaAutomation.Hub.Catalog.version/0`) for #{60} seconds in this module's table, so
  `lua_docs` and the start of a script read no query and build nothing while it is kept. A tool an
  extension adds, or an MCP's edit, shows at once, as either changes the key; a tool turned off, a
  rule or a permission changed shows here within that time. The door judges every call as it stands then, so a tool still named here
  after it was hidden answers `not_found`. The table is owned by this module's process
  (`start_link/1`); with no table (a test that runs without the application), every read builds
  the surface again.
  """

  use GenServer
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{Caller, Catalog, Hints, Tool}
  alias MishkaAutomation.Hub.Lua, as: CodeMode

  @table __MODULE__
  @ttl_ms 60_000
  @root "cms"
  @listed 100
  @topics ~w(filters pagination fields include errors sites)

  @typedoc "A branch of the namespaces: a key to a deeper branch or to a tool's name."
  @type branch :: %{String.t() => branch() | String.t()}

  @typedoc "What a script of one caller may call, see the moduledoc."
  @type surface :: %{
          tools: %{String.t() => Tool.t()},
          spaces: branch(),
          paths: %{String.t() => String.t()},
          lua: %{String.t() => String.t()}
        }

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])
    {:ok, %{}}
  end

  @doc "The root namespace of every tool in a script: `#{@root}`."
  @spec root() :: String.t()
  def root, do: @root

  @doc "The topics `named/2` answers."
  @spec topics() :: [String.t()]
  def topics, do: @topics

  @doc "What a script of `caller` may call, kept for a while (see the moduledoc). No query while kept."
  @spec surface(Caller.t()) :: surface()
  def surface(%Caller{} = caller) do
    key =
      {caller.site_id, caller.group, caller.client_id || Caller.user_id(caller), caller.read_only,
       caller.open, :erlang.phash2({caller.tool_group, caller.rules}), Catalog.version()}

    now = System.monotonic_time(:millisecond)

    case :ets.whereis(@table) do
      :undefined -> caller |> CodeMode.tools() |> built()
      _table -> kept(:ets.lookup(@table, key), key, now, caller)
    end
  end

  defp kept([{_kept, surface, until}], _key, now, _caller) when until > now, do: surface

  defp kept(_missing_or_old, key, now, caller) do
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", now}], [true]}])
    surface = caller |> CodeMode.tools() |> built()
    :ets.insert(@table, {key, surface, now + @ttl_ms})
    surface
  end

  @doc """
  Drops every kept surface, so the next read builds it again: a test that changes what a caller
  may call and reads it again within the time a surface is kept.
  """
  @spec forget() :: :ok
  def forget do
    if :ets.whereis(@table) != :undefined, do: :ets.delete_all_objects(@table)
    :ok
  end

  @doc """
  The surface of `tools`, see the moduledoc. Pure: a tool's place in the tree depends only on the
  names, the first by name kept where two meet.
  """
  @spec built([Tool.t()]) :: surface()
  def built(tools) do
    {spaces, lua} =
      tools
      |> Enum.sort_by(& &1.name)
      |> Enum.reduce({%{}, %{}}, fn %Tool{name: name}, {spaces, lua} ->
        case placed(String.split(name, [":", "."]), name, spaces) do
          {:ok, spaces} -> {spaces, Map.put(lua, name, path(name))}
          :taken -> {spaces, lua}
        end
      end)

    %{
      tools: Map.new(tools, &{&1.name, &1}),
      spaces: spaces,
      lua: lua,
      paths: Map.new(lua, fn {name, path} -> {path, name} end)
    }
  end

  defp placed([last], _name, branch) when is_map_key(branch, last), do: :taken
  defp placed([last], name, branch), do: {:ok, Map.put(branch, last, name)}

  defp placed([segment | rest], name, branch) do
    case Map.get(branch, segment, %{}) do
      %{} = deeper ->
        with {:ok, deeper} <- placed(rest, name, deeper),
             do: {:ok, Map.put(branch, segment, deeper)}

      _tool ->
        :taken
    end
  end

  @doc """
  The namespace a script calls the tool `name` by: `#{@root}` and the name split at each `:` and
  `.`. A name another holds is not in the tree (`built/1`) and is called with `hub.call`.

      Docs.path("blog:blog_post:read")  #=> "cms.blog.blog_post.read"
  """
  @spec path(String.t()) :: String.t()
  def path(name), do: Enum.join([@root | String.split(name, [":", "."])], ".")

  @doc """
  What `lua_docs` answers `caller` for `name` or `search` (one of them, or neither): the index,
  one page, or the ranked tools; `{:refused, :not_found}` for a name that is none of them.
  """
  @spec answer(Caller.t(), String.t() | nil, String.t() | nil) :: map() | {:refused, :not_found}
  def answer(caller, name, search) do
    case {blank(name), blank(search)} do
      {nil, nil} -> index(caller)
      {name, nil} -> named(caller, name)
      {nil, search} -> searched(caller, search)
    end
  end

  defp blank(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      text -> text
    end
  end

  defp blank(_none), do: nil

  @doc "The index for `caller`, see the moduledoc."
  @spec index(Caller.t()) :: map()
  def index(%Caller{} = caller) do
    surface = surface(caller)

    %{
      "status" => "ok",
      "guide" => guide(),
      "count" => map_size(surface.tools),
      "topics" => @topics
    }
    |> Map.merge(listed(@root, surface.spaces, surface))
  end

  @doc "One tool, namespace or topic for `caller`, see the moduledoc."
  @spec named(Caller.t(), String.t()) :: map() | {:refused, :not_found}
  def named(%Caller{} = caller, name) when name in @topics,
    do: %{"status" => "ok", "topic" => name, "text" => topic(name, Caller.master?(caller))}

  def named(%Caller{} = caller, name) do
    surface = surface(caller)
    tool_name = Map.get(surface.paths, name, name)

    case {Map.fetch(surface.tools, tool_name), space(surface.spaces, name)} do
      {{:ok, tool}, _space} -> tool_page(tool, surface)
      {:error, %{} = branch} -> space_page(name, branch, surface)
      {:error, nil} -> {:refused, :not_found}
    end
  end

  @doc "The best tools of `caller` for `text`, see the moduledoc."
  @spec searched(Caller.t(), String.t()) :: map()
  def searched(%Caller{} = caller, text) do
    surface = surface(caller)

    %{tools: tools, by: by} =
      Catalog.search(caller, caller.group, text, Map.values(surface.tools))

    %{
      "status" => "ok",
      "search" => text,
      "tools" => Enum.map(tools, &entry(&1, surface)),
      "found_by" => to_string(by)
    }
  end

  defp space(spaces, @root), do: spaces

  defp space(spaces, name) do
    case String.split(name, ".") do
      [@root | segments] when segments != [] -> get_in(spaces, segments) |> branch_only()
      _other -> nil
    end
  end

  defp branch_only(%{} = branch), do: branch
  defp branch_only(_tool_or_nil), do: nil

  defp tool_page(tool, surface) do
    schema = Tool.schema(tool)

    tool
    |> entry(surface)
    |> Map.merge(%{"status" => "ok", "arguments" => schema})
    |> Hints.put(tool, schema)
  end

  defp space_page(name, branch, surface),
    do: Map.merge(%{"status" => "ok", "name" => name}, listed(name, branch, surface))

  # The namespaces and the tools right under `branch`, at most @listed of each.
  defp listed(prefix, branch, surface) do
    {spaces, tools} =
      branch
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.split_with(&is_map(elem(&1, 1)))

    %{
      "namespaces" =>
        spaces
        |> Enum.take(@listed)
        |> Enum.map(fn {key, deeper} ->
          %{"name" => "#{prefix}.#{key}", "tools" => count(deeper)}
        end),
      "tools" =>
        tools
        |> Enum.take(@listed)
        |> Enum.map(fn {_key, name} -> surface.tools |> Map.fetch!(name) |> entry(surface) end),
      "more" => length(spaces) > @listed or length(tools) > @listed
    }
  end

  defp count(%{} = branch), do: branch |> Map.values() |> Enum.sum_by(&count/1)
  defp count(_tool), do: 1

  defp entry(tool, surface),
    do: %{
      "name" => tool.name,
      "lua" => Map.get(surface.lua, tool.name),
      "summary" => tool.summary,
      "risk" => to_string(tool.risk)
    }

  defp guide,
    do:
      plain(
        "default",
        gettext_noop("""
        Write one Lua script; it runs as you, on this site, within the site's time and memory limits.
        Call a tool by its namespace, cms.<name split at : and .>, with one table: cms.blog.blog_post.read(\\{ limit = 5 \\}) is hub.call("blog:blog_post:read", \\{ limit = 5 \\}). The table is the arguments call_tool takes.
        A call answers its result, or nil and an error table: local posts, err = cms.blog.blog_post.read(\\{\\}); if not posts then return err.errors[1].code end. assert(...) raises it.
        A tool that asks a person first stops the script there: the answer is asked, with the call id for decision_status, and the calls before it.
        print(...) lines come back in log. Return one value to answer it (a table for many): a second value is read as an error. There is no os, io, load or require.
        lua_docs with name reads one namespace, tool or topic; with search it finds tools by words.
        """),
        []
      )

  defp topic("filters", _master?),
    do:
      plain(
        "default",
        gettext_noop("""
        A read takes filter beside its other arguments: \\{ filter = \\{ status = \\{ eq = "draft" \\} \\} \\}. Each key is a field; each operator (eq, not_eq, greater_than, less_than, in, is_nil…) is the one its arguments list for that field. Combine with and, or and not: \\{ filter = \\{ ["or"] = \\{ \\{ status = \\{ eq = "a" \\} \\}, \\{ status = \\{ eq = "b" \\} \\} \\} \\} \\}. A related record's field is named under its relationship: \\{ filter = \\{ project = \\{ name = \\{ eq = "Website" \\} \\} \\} \\}. sort is a list of \\{ field = "title", direction = "asc" \\}.
        """),
        []
      )

  defp topic("pagination", _master?),
    do:
      plain(
        "default",
        gettext_noop("""
        A read answers records and more: more is true when there are more records than it answered. It answers at most its page size at a time (its arguments' limit says the most, often 100): page with limit and offset, \\{ limit = 20, offset = 20 \\}. result_type = "count" counts the records instead. An answer too big for one call holds its first records and a note that says how to ask for less.
        """),
        []
      )

  defp topic("fields", _master?),
    do:
      plain(
        "default",
        gettext_noop("""
        A read takes fields, the names of the fields to answer: \\{ fields = \\{ "title", "slug" \\} \\} answers each record's id, title and slug only. The names a read takes are its arguments' fields list. Without fields a read answers every attribute; a calculation or a count, such as latest_version or version_count, is answered only when fields names it. A field you may not read is left out. A create or an update takes fields too and answers only them. fields may also name the fields by type, the related records of include too: \\{ fields = \\{ blog_post = \\{ "title" \\}, tag = \\{ "name" \\} \\} \\}. A calculation that takes arguments gets them in field_inputs, by type then calculation: \\{ fields = \\{ "version_preview" \\}, field_inputs = \\{ page = \\{ version_preview = \\{ version_id = "..." \\} \\} \\} \\}; one it needs refuses the call with the code required until it is there. A name it does not take refuses the call with the code invalid_input.
        """),
        []
      )

  defp topic("include", _master?),
    do:
      plain(
        "default",
        gettext_noop("""
        A read takes include, the related records to answer with each record, as JSON:API's include: \\{ include = \\{ "tags", "comments.author" \\} \\} answers each record's tags and its comments, each comment with its author. The names a read takes are its arguments' include list; a path joins relationships with a dot, and may go on from a listed one where the list takes any path. Each relationship answers its related records you may read, a few at a time (a note says when there are more), never a password or a secret. A name it does not take refuses the call with the code invalid_input and the names it takes.
        """),
        []
      )

  defp topic("errors", _master?),
    do:
      plain(
        "default",
        gettext_noop("""
        A call that did not run answers nil and an error table: \\{ class = "...", errors = \\{ \\{ code = "...", fields = \\{...\\}, message = "..." \\} \\} \\}. class is invalid, forbidden, not_found or unknown. The codes: not_found (no tool of this name is open to you), invalid_input (an argument it does not take; the message names it), slow_down (too many calls this minute; wait_ms says how long to wait), person (only a person may do it; prepare the work and ask them), check (a check of this site refused it), site (only a master names a site), failed (the action itself refused; the message says why).
        """),
        []
      )

  defp topic("sites", true),
    do:
      plain(
        "default",
        gettext_noop("""
        You are a master: a call acts on this address's site unless it names another with site, by its id or its host: cms.blog.blog_post.read(\\{ site = "shop.example.com" \\}). Each call names its own; the tool is judged on that site too.
        """),
        []
      )

  defp topic("sites", false),
    do:
      plain(
        "default",
        gettext_noop("""
        Every call acts on this site. Only a master names another site with site; sent by anyone else, the call is refused with the code site.
        """),
        []
      )
end
