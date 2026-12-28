# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnCase do
  @moduledoc """
  Test case for the extension's pages, standing in for the CMS's `MishkaCmsWeb.ConnCase`:
  `MishkaAutomation.Test.Case` (the sandbox, the rows and the helpers) and a `conn` pointed at
  `MishkaAutomation.TestEndpoint`, so the suite runs without the CMS around it, and
  `settled/1`, `attribute_words/3`, `press_escape/1`, `after_submit/2` and `end_tries/1`.

  The request helpers are the core's, which ships them in its `lib` for an extension's suite
  (`MishkaCmsCore.ConnCase`).
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions, only: [assert_receive: 1]

  @looks 200

  using opts do
    quote do
      use MishkaAutomation.Test.Case, unquote(opts)

      @endpoint MishkaAutomation.TestEndpoint
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import MishkaCmsCore.ConnCase

      import MishkaAutomation.ConnCase,
        only: [
          attribute_words: 3,
          press_escape: 1,
          end_tries: 1,
          after_submit: 2,
          settled: 1
        ]
    end
  end

  setup do
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc """
  Waits until the page `view` is done, and answers the page: no message waits in its mailbox, and
  neither it nor one of its components runs an async read, both seen at the same instant.

  A page's reads come in chains: a table drawn by one read starts its own, and a broadcast is read
  after a message the page sends itself. `render/1` waits for the messages before it and
  `render_async/2` for the reads that run when it is called, so a count of them passes only while
  the chain is no longer than the count. This looks from inside the page's process, between two of
  its messages: a read that runs is waited for, and a message that waits is handled before the next
  look, which comes behind it.

      view |> element("[data-testid=save]") |> render_click()
      assert view |> settled() |> has_element?("[data-testid=saved]")

  What a page does later by a timer is not waited for. A page that always has more to do raises after
  #{@looks} looks: wait there for the event itself, with `assert_receive` and a pattern. Do the same
  where a test waits for one event it can name.
  """
  @spec settled(struct()) :: struct()
  def settled(%Phoenix.LiveViewTest.View{} = view), do: settled(view, at_work(view), @looks)

  defp settled(view, {[], 0}, _looks) do
    _html = Phoenix.LiveViewTest.render(view)
    view
  end

  defp settled(view, {reads, waiting}, 0) do
    raise "#{inspect(view.module)} is not done after #{@looks} looks: #{waiting} messages waiting, " <>
            "reads running: #{inspect(reads)}. Wait for the event itself with assert_receive."
  end

  defp settled(view, {[], _waiting}, looks), do: settled(view, at_work(view), looks - 1)

  defp settled(view, {_reads, _waiting}, looks) do
    _html = Phoenix.LiveViewTest.render_async(view)
    settled(view, at_work(view), looks - 1)
  end

  defp at_work(%{pid: pid}) do
    test = self()
    look = make_ref()

    :sys.replace_state(pid, fn page ->
      {:message_queue_len, waiting} = Process.info(self(), :message_queue_len)
      send(test, {look, reads(page), waiting})
      page
    end)

    assert_receive {^look, reads, waiting}
    {reads, waiting}
  end

  defp reads(%{socket: socket, components: {components, _ids, _next}}) do
    parts = for {_cid, {_module, _id, _assigns, private, _prints}} <- components, do: private

    for private <- [socket.private | parts],
        {name, _task} <- Map.get(private, :live_async, %{}),
        do: name
  end

  @doc """
  The values of the attribute `name` of every element `selector` finds in `page` (a LiveView, or
  its rendered HTML), without the bidi isolates the core's MF2 messages put around each
  placeholder: for a `title`, `aria-label`, `value` or `placeholder` that holds a sentence, where
  an attribute selector would have to spell the marks.

      assert attribute_words(view, "[data-testid=trust-raise]", "title") == ["It can't ask yet."]
  """
  @spec attribute_words(struct() | String.t(), String.t(), String.t()) ::
          [String.t()]
  def attribute_words(page, selector, name) when is_binary(selector) and is_binary(name) do
    page
    |> html()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
    |> Enum.map(&MishkaCmsCore.Test.Text.unmarked/1)
  end

  @doc """
  A setup for a suite, not an async one, whose pages try a template or a step: before a test's
  database is taken back, the tries of its pages have ended with them
  (`MishkaAutomation.Template.Page.Try.watch/2`).
  """
  @spec end_tries(map()) :: :ok
  def end_tries(_context) do
    ExUnit.Callbacks.on_exit(fn ->
      for pid <- Task.Supervisor.children(MishkaAutomation.Template.Page.Try.tasks()) do
        ref = Process.monitor(pid)
        assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
      end
    end)
  end

  @doc """
  Presses Escape on the page `view` as a browser does: every element that listens for it on the
  window hears it, a hidden window or drawer too, and what each tells the page is sent, also through
  a window's own `data-cancel` (`JS.exec`). A browser sends them all at once, and `close_window` only
  asks its page to close after what is already in its mailbox, so the page's own events come first.
  Answers the page.
  """
  @spec press_escape(struct()) :: String.t()
  def press_escape(view) do
    page = view |> html() |> LazyHTML.from_fragment()

    page
    |> LazyHTML.query("[phx-window-keydown][phx-key=escape i]")
    |> LazyHTML.attribute("phx-window-keydown")
    |> Enum.flat_map(&pushes(&1, page))
    |> Enum.sort_by(&(&1["event"] == "close_window"))
    |> Enum.each(&told(view, &1))

    html(view)
  end

  @doc """
  What the page `view` has the browser run on `target` once a submit is answered
  (`MishkaAutomationWeb.Helpers.after_submit/3`), as decoded `JS` commands: the browser says that
  the answer is drawn, as it does by itself, and the page's move comes after that.
  """
  @spec after_submit(struct(), String.t()) :: [list()]
  def after_submit(view, target) do
    [["push", push]] = moved(view, target)
    told(view, push)
    moved(view, target)
  end

  defp moved(%{proxy: {ref, _topic, _pid}}, target) do
    assert_receive {^ref, {:push_event, "gervaz:exec-js", %{target: ^target, js: js}}}
    JSON.decode!(js)
  end

  defp pushes("[" <> _rest = commands, page) do
    commands
    |> JSON.decode!()
    |> Enum.flat_map(fn
      ["push", push] -> [push]
      ["exec", %{"attr" => name, "to" => to}] -> page |> kept(to, name) |> pushes(page)
      _in_the_browser -> []
    end)
  end

  defp pushes("", _page), do: []
  defp pushes(event, _page), do: [%{"event" => event}]

  defp kept(page, to, name),
    do: page |> LazyHTML.query(to) |> LazyHTML.attribute(name) |> List.first("")

  defp told(view, %{"event" => event} = push) do
    value = Map.put(push["value"] || %{}, "key", "Escape")

    case push["target"] do
      nil -> Phoenix.LiveViewTest.render_click(view, event, value)
      cid -> view |> targeted(cid) |> Phoenix.LiveViewTest.render_click(event, value)
    end
  end

  defp targeted(view, cid) when is_integer(cid),
    do: Phoenix.LiveViewTest.with_target(view, "[data-phx-component='#{cid}']")

  defp targeted(view, selector), do: Phoenix.LiveViewTest.with_target(view, selector)

  defp html(html) when is_binary(html), do: html
  defp html(view), do: Phoenix.LiveViewTest.render(view)
end
