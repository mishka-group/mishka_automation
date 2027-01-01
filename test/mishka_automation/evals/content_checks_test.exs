# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.SpellingContractTest do
  @moduledoc "The check `text.spelling` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Spelling,
    options: %{path: "output.text", language: "en"},
    pass: %{"output" => %{"text" => "The mug is back on Monday."}},
    fail: %{"output" => %{"text" => "The mug is back on teh shelf."}},
    skipped: %{"output" => %{"text" => ""}},
    no_result: %{"output" => %{}}
end

defmodule MishkaAutomation.Evals.ContentChecksTest.Welsh do
  @moduledoc false
  use MishkaAutomation.Evals.Proofreader,
    key: "probe.cy",
    label: "Welsh",
    summary: "Knows one wrong word.",
    language: "cy"

  @impl true
  def read(text) do
    if text =~ "bara menyn", do: [%{found: "bara", said: "\"bara\" is wrong here"}], else: []
  end
end

defmodule MishkaAutomation.Test.Hooks.WelshReader do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Evals.ContentChecksTest.Welsh]}}
end

defmodule MishkaAutomation.Evals.ContentChecksTest do
  @moduledoc """
  The checks that read a text (#336): "Links resolve" opens every address the way a step reaches
  another server, and "Grammar and spelling" reads each paragraph with its language's proofreader.
  """
  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Evals.Check.{Links, Spelling, Texts}
  alias MishkaAutomation.Evals.Proofreader.English

  @base "http://93.184.215.14"

  describe "the paragraphs of a value" do
    test "Markdown, HTML and an editor's document are read alike, code left out" do
      markdown = """
      # Mugs

      The [blue one](#{@base}/blue) and `teh code`.

      ```
      #{@base}/code
      ```

      - First: #{@base}/list.
      - Second, [about us](/about)
      """

      assert [
               %{where: "paragraph 1", text: "Mugs", links: []},
               %{where: "paragraph 2", links: [@base <> "/blue"]},
               %{where: "paragraph 4", links: [@base <> "/list"]},
               %{where: "paragraph 5", links: ["/about"]}
             ] = parts(markdown)

      html = ~s(<h2>Mugs</h2><p>A <a href="#{@base}/blue?a=1&amp;b=2">blue</a> one</p>)

      assert [
               %{where: "paragraph 1", text: "Mugs"},
               %{where: "paragraph 2", text: "A blue one", links: [@base <> "/blue?a=1&b=2"]}
             ] = parts(html)

      doc = %{
        "type" => "doc",
        "content" => [
          %{"type" => "heading", "content" => [%{"type" => "text", "text" => "Mugs"}]},
          %{"type" => "codeBlock", "content" => [%{"type" => "text", "text" => "teh"}]},
          %{
            "type" => "paragraph",
            "content" => [
              %{"type" => "text", "text" => "A "},
              %{
                "type" => "text",
                "text" => "blue one",
                "marks" => [%{"type" => "link", "attrs" => %{"href" => @base <> "/blue"}}]
              }
            ]
          }
        ]
      }

      assert [
               %{where: "text, paragraph 1", text: "Mugs"},
               %{where: "text, paragraph 3", text: "A blue one", links: [@base <> "/blue"]}
             ] = parts(%{"text" => doc, "usage" => %{"model" => "x"}})
    end
  end

  defp parts(value),
    do: for(part <- value |> Texts.parts() |> elem(1), do: %{part | where: unmarked(part.where)})

  describe "Links resolve" do
    test "says which links lead nowhere, in which paragraph, and not what they were asked with" do
      answers(%{"/blue" => 200, "/gone" => 404, "/busy" => 503, "/shy" => 403})

      text = "The [blue](#{@base}/blue) mug.\n\nThe [red](#{@base}/gone?key=abc) one."
      assert %{status: :fail, reason: "1 link leads nowhere.", evidence: evidence} = links(text)

      assert [%{"said" => said, "where" => where}] = evidence["problems"]
      assert unmarked(said) == @base <> "/gone returns 404"
      assert unmarked(where) == "paragraph 2"

      assert %{status: :no_result, reason: "1 link gave no answer" <> _rest} =
               links("[busy](#{@base}/busy)")

      assert %{status: :pass, reason: reason} = links("[shy](#{@base}/shy) and [us](/about)")
      assert unmarked(reason) =~ "The link answers. 1 turns a machine away"
      assert unmarked(reason) =~ "1 was not opened."
      assert %{status: :skipped} = links("No link at all.")
    end

    test "opens only the hosts it is given, and follows a redirect to no other" do
      test = self()

      stub_net(fn conn ->
        send(test, {:asked, conn.host})

        conn
        |> Plug.Conn.put_resp_header("location", "http://93.184.215.15/")
        |> Plug.Conn.send_resp(301, "")
      end)

      text = "[a](#{@base}/a) and [b](http://93.184.215.16/?q=all)"
      known = %{site_id: nil, hosts: ["93.184.215.14"]}
      assert %{status: :pass, reason: reason} = links(text, known)
      assert unmarked(reason) =~ "1 was not opened."
      assert_received {:asked, "93.184.215.14"}
      refute_received {:asked, _host}

      assert %{status: :skipped, reason: reason} = links(text, %{known | hosts: []})
      assert reason =~ "so they were not opened"
      refute_received {:asked, _host}
    end

    test "a server that knows no HEAD is asked for the page, a redirect is followed once" do
      test = self()

      stub_net(fn conn ->
        send(test, {conn.method, conn.request_path})

        case {conn.method, conn.request_path} do
          {"HEAD", "/page"} ->
            Plug.Conn.send_resp(conn, 405, "")

          {_any, "/old"} ->
            conn |> Plug.Conn.put_resp_header("location", "/page") |> Plug.Conn.send_resp(301, "")

          _page ->
            Plug.Conn.send_resp(conn, 200, "ok")
        end
      end)

      assert %{status: :pass} = links("[a](#{@base}/old)")
      assert_received {"HEAD", "/old"}
      assert_received {"HEAD", "/page"}
      assert_received {"GET", "/old"}
      assert_received {"GET", "/page"}
    end

    test "an address inside this network is never opened, one a page sends on to neither" do
      test = self()

      stub_net(fn conn ->
        send(test, {:asked, conn.host})

        conn
        |> Plug.Conn.put_resp_header("location", "http://10.0.0.5/")
        |> Plug.Conn.send_resp(302, "")
      end)

      for inside <- ["http://127.0.0.1/admin", "http://169.254.169.254/latest", "http://[::1]/"] do
        assert %{status: :fail, evidence: evidence} = links("[in](#{inside})")
        assert [%{"said" => said}] = evidence["problems"]
        assert said =~ "inside this network"
      end

      refute_received {:asked, _host}

      assert %{status: :fail, evidence: evidence} = links("[on](#{@base}/on)")
      assert [%{"said" => said}] = evidence["problems"]
      assert said =~ "inside this network"
    end

    test "opens each address once, and no more than it may" do
      test = self()

      stub_net(fn conn ->
        send(test, {:asked, conn.request_path})
        Plug.Conn.send_resp(conn, 200, "")
      end)

      text = for n <- [1, 1, 2, 3], into: "", do: "[#{n}](#{@base}/#{n}) "

      assert %{status: :pass, reason: reason} =
               grade(Links, %{path: "output.text", most: 2}, text)

      assert unmarked(reason) == "All 2 links answer. 1 was not opened."
      assert_received {:asked, "/1"}
      assert_received {:asked, "/2"}
      refute_received {:asked, _path}
    end
  end

  describe "Grammar and spelling" do
    test "names each mistake with its paragraph, in English" do
      text =
        "We recieve mugs.\n\nThe mug is back back in a old box , and it could of been a hour late."

      assert %{status: :fail, measure: 6, evidence: evidence} = spelling(text)

      assert for(
               %{"said" => said, "where" => where} <- evidence["problems"],
               do: {unmarked(where), unmarked(said)}
             ) == [
               {"paragraph 1", ~s("recieve": write "receive")},
               {"paragraph 2", ~s("back back": write "back")},
               {"paragraph 2", ~s("could of": write "could have")},
               {"paragraph 2", ~s("a old": write "an old")},
               {"paragraph 2", ~s("a hour": write "an hour")},
               {"paragraph 2", ~s("box ,": write "box,")}
             ]
    end

    test "leaves a right text alone, a name, letters said one by one and a site's own word too" do
      for right <- [
            "Duran Duran had had enough, and all that that means is a European tour.",
            "An SQL file, a UI, a user, an hour, a one-off, a university and an umbrella.",
            "See https://example.com/teh/recieve or write to teh@example.com.",
            "A 5 mm hole. An 8 mm hole. It costs 5 euros."
          ],
          do: assert(English.read(right) == [], right)

      assert %{status: :pass} =
               grade(
                 Spelling,
                 %{path: "output.text", language: "en", words: ["Teh"]},
                 "Our Teh brand."
               )
    end

    test "is skipped for a language nobody reads, and read by one that is added" do
      arabic = "السلام عليكم، هذا نص عربي قصير."
      assert %{status: :skipped, reason: reason} = grade(Spelling, %{path: "output.text"}, arabic)
      assert unmarked(reason) == "No checker reads this language (ar)."

      options = %{path: "output.text", language: "cy"}
      assert %{status: :skipped} = grade(Spelling, options, "bara menyn")
      :ok = plug_in(:proofreaders, MishkaAutomation.Test.Hooks.WelshReader)
      assert %{status: :fail} = grade(Spelling, options, "bara menyn")
    end
  end

  defp answers(statuses),
    do: stub_net(&Plug.Conn.send_resp(&1, Map.fetch!(statuses, &1.request_path), ""))

  defp links(text, context \\ %{site_id: nil}),
    do: grade(Links, %{path: "output.text"}, text, context)

  defp spelling(text), do: grade(Spelling, %{path: "output.text", language: "en"}, text)

  defp grade(check, options, text, context \\ %{site_id: nil}) do
    {:ok, options} = MishkaAutomation.Evals.Grader.options(check, options)
    check.grade(%{data: %{"output" => %{"text" => text}}}, options, context)
  end
end
