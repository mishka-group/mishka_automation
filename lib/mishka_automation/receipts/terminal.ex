# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Terminal do
  @moduledoc """
  Receipts for a developer in IEx or a terminal (#86). `MishkaAutomation.Receipts.show/1`,
  `recent/1` and `tail/1` are these, and `mix mishka_automation.receipts` prints what `recent/1`
  does:

      MishkaAutomation.Receipts.recent(site: "shop.example.com", status: :failed)
      19:20:03  Failed           blog:blog_post:publish  rcpt_4k2…  stopped at Read back from the database
      :ok

      MishkaAutomation.Receipts.show("rcpt_4k2…")
      blog:blog_post:publish: Failed
      rcpt_4k2…  An agent asked, 23 December 2026 19:20:03 UTC, 4.1 ms
        verified    app   Action committed
        failed      db    Read back from the database (mismatch)
                          expected status: published
                          observed status: draft

  They only read, and as a person: `developer/1` picks a master, or an admin of the site named, whose
  permissions the receipts' reading rule checks as everywhere; `actor:` names another. This node's
  memory is read first and then the saved rows, so a receipt is there the moment it ends, and one of
  another node or of an hour ago too.

  ## Options of `recent/1` and `tail/1`

    * `:site` - a site's host, its frontend domain or its id; every site when left out.
    * `:operation`, `:status` - only these.
    * `:since` - a `DateTime`, or a number of minutes ago.
    * `:limit` - 20, at most 100.
    * `:actor` - who reads, `developer/1` when left out.
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.SiteNamed
  alias MishkaAutomation.{Receipts, Topics}
  alias MishkaAutomationWeb.Control.ReceiptTrace
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Agent.Receipts, as: CoreReceipts
  alias MishkaCmsCore.Runtime.States.SiteState

  @admin ["admin:dashboard:*", "*"]
  # The marks a translated sentence puts around its values, which a terminal draws as boxes.
  @isolates ["\u2066", "\u2067", "\u2068", "\u2069"]

  @doc "Prints the receipt `id` stage by stage, or that there is none to read."
  @spec show(String.t(), keyword()) :: :ok
  def show(id, opts \\ []) do
    case Receipts.fetch(id, actor(opts, nil)) do
      {:ok, receipt} -> receipt |> words() |> IO.puts()
      {:error, :not_found} -> IO.puts("No receipt #{id} that you may read.")
    end
  end

  @doc "Prints the newest receipts, a line each, the newest last as a log reads."
  @spec recent(keyword()) :: :ok
  def recent(opts \\ []) do
    case list(opts) do
      [] -> IO.puts("No receipts.")
      receipts -> receipts |> Enum.reverse() |> Enum.each(&IO.puts(line(&1)))
    end
  end

  @doc """
  What `recent/1` prints, the newest first, each as `MishkaAutomation.Receipts.public/1` says it: this
  node's memory and the saved rows, a receipt once.
  """
  @spec list(keyword()) :: [map()]
  def list(opts \\ []) do
    site_id = site_id(opts)
    actor = actor(opts, site_id)
    args = args(opts)

    held =
      CoreReceipts.recent(
        actor,
        args |> Map.reject(&is_nil(elem(&1, 1))) |> Map.put(:site_id, site_id) |> held()
      )

    (Enum.map(held, &Receipts.public/1) ++ Receipts.newest(args, actor, site_id: site_id))
    |> Enum.uniq_by(& &1["id"])
    |> Enum.sort_by(& &1["finished_at"], :desc)
    |> Enum.take(args.limit)
  end

  defp held(%{site_id: nil} = args), do: args |> Map.delete(:site_id) |> Map.to_list()
  defp held(args), do: Map.to_list(args)

  defp args(opts) do
    %{
      operation: opts[:operation],
      status: status(opts[:status]),
      since: since(opts[:since]),
      limit: opts |> Keyword.get(:limit, 20) |> min(100) |> max(1)
    }
  end

  defp status(nil), do: nil

  defp status(name) do
    Enum.find(MishkaAutomation.Receipt.statuses(), &(to_string(&1) == to_string(name))) ||
      raise ArgumentError, "a receipt has no status #{inspect(name)}"
  end

  defp since(minutes) when is_integer(minutes),
    do: DateTime.add(DateTime.utc_now(), -minutes, :minute)

  defp since(at), do: at

  @doc "Prints new receipts as they arrive, saved by any node, until Enter is pressed."
  @spec tail(keyword()) :: :ok
  def tail(opts \\ []) do
    follower = Task.async(fn -> follow(opts, &IO.puts(line(&1))) end)
    IO.gets("Waiting for receipts. Press Enter to stop.\n")
    Task.shutdown(follower, :brutal_kill)
    :ok
  end

  @doc """
  Hands `heard` each receipt that is saved from now on and that the reader may read, in the calling
  process, for ever: `tail/1` runs it in a task. A receipt saved again with a late stage is handed
  again. `ready` is called once it listens.
  """
  @spec follow(keyword(), (map() -> term()), (-> term())) :: no_return()
  def follow(opts, heard, ready \\ fn -> :ok end) do
    site_id = site_id(opts)
    actor = actor(opts, site_id)

    for id <- if(site_id, do: [site_id], else: Enum.map(SiteState.get_active_sites(), & &1.id)),
        topic <- Topics.events(id),
        do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    ready.()
    listen(args(opts), actor, heard)
  end

  defp listen(args, actor, heard) do
    receive do
      %{payload: %Ash.Notifier.Notification{data: %{receipt_id: id, site_id: site_id}}} ->
        with {:ok, receipt} <- Receipts.fetch(id, actor, site_id: site_id),
             true <- wanted?(receipt, args),
             do: heard.(receipt)

      _another_event ->
        :ok
    end

    listen(args, actor, heard)
  end

  defp wanted?(receipt, args) do
    args.operation in [nil, receipt["operation"]] and
      (args.status == nil or to_string(args.status) == receipt["status"])
  end

  @doc "One receipt (`MishkaAutomation.Receipts.public/1`) on one line."
  @spec line(map()) :: String.t()
  def line(receipt) do
    stopped = stopped(receipt)

    [
      time(receipt["finished_at"]),
      receipt["status"] |> ReceiptTrace.status_word() |> String.pad_trailing(15),
      receipt["operation"],
      receipt["id"],
      stopped && "stopped at " <> ReceiptTrace.stage_word(stopped)
    ]
    |> Enum.filter(& &1)
    |> Enum.join("  ")
    |> plain()
  end

  @doc """
  A receipt (`MishkaAutomation.Receipts.public/1`) in words, stage by stage, as `show/1` prints it and
  a failed assertion of a test does (`MishkaAutomation.Test.ReceiptAssertions`).
  """
  @spec words(map()) :: String.t()
  def words(receipt) do
    head = "#{receipt["operation"]}: #{ReceiptTrace.status_word(receipt["status"])}"

    about =
      "#{receipt["id"]}  asked by #{receipt["source"]}, #{receipt["finished_at"]}, #{ms(receipt["elapsed_us"])}"

    [head, about | Enum.flat_map(receipt["stages"], &stage/1)]
    |> Enum.join("\n")
    |> plain()
  end

  defp stage(stage) do
    named = ReceiptTrace.stage_word(stage)
    reason = if stage["reason"], do: " (#{stage["reason"]})", else: ""

    head =
      "  #{String.pad_trailing(to_string(stage["status"]), 11)} #{String.pad_trailing(to_string(stage["layer"]), 5)} #{named}#{reason}"

    [head | values("expected", stage["expected"]) ++ values("observed", stage["observed"])]
  end

  defp values(_word, none) when none in [nil, %{}], do: []

  defp values(word, %{} = values) do
    for {field, value} <- Enum.sort(values),
        do: String.duplicate(" ", 20) <> "#{word} #{field}: #{inspect(value)}"
  end

  defp stopped(%{"status" => "verified"}), do: nil
  defp stopped(receipt), do: Receipts.stopped_at(receipt["stages"], receipt["required"] || [])

  defp time(at) when is_binary(at), do: String.slice(at, 11, 8)
  defp time(_none), do: "        "

  defp ms(us) when is_integer(us), do: "#{Float.round(us / 1_000, 1)} ms"
  defp ms(_none), do: "no time"

  defp plain(text), do: String.replace(text, @isolates, "")

  defp site_id(opts) do
    case opts[:site] do
      nil ->
        nil

      name ->
        case SiteNamed.id(name) do
          {:ok, id} -> id
          {:error, sentence} -> raise ArgumentError, sentence
        end
    end
  end

  defp actor(opts, site_id), do: opts[:actor] || developer(site_id)

  @doc """
  Who a developer at the terminal reads as: the first master with the whole dashboard, else the first
  such admin of `site_id`. It raises when there is none, rather than read past the permissions.
  """
  @spec developer(String.t() | nil) :: struct()
  def developer(site_id \\ nil) do
    User
    |> Ash.Query.filter(exists(permissions, name in ^@admin))
    |> of_site(site_id)
    |> Ash.Query.sort(site_id: :asc_nils_first, id: :asc)
    |> Ash.Query.limit(1)
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read_one!(authorize?: false, tenant: nil)
    |> case do
      nil -> raise ArgumentError, "no master account to read as: make one, or name one as actor:"
      person -> person
    end
  end

  defp of_site(query, nil), do: Ash.Query.filter(query, is_nil(site_id))

  defp of_site(query, site_id),
    do: Ash.Query.filter(query, is_nil(site_id) or site_id == ^site_id)
end
