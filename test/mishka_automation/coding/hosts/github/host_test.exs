# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHubTest do
  @moduledoc """
  GitHub as a code host (#24), against answers written from its docs, not recorded
  (`MishkaAutomation.Test.CodeShelf`): the repositories of a token, an issue with its comments, the
  tree of a commit, statuses, and a pull request that opens only for the branch that was checked.
  Each refusal is one sentence, and the token is in none of them.
  """
  use MishkaAutomation.Test.Case, async: true

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.CodeShelf

  alias MishkaAutomation.Coding.Hosts.GitHub
  alias MishkaAutomation.Plugins

  setup :automation_site

  setup ctx, do: %{connection: connection!(opts(ctx))}

  defp asked do
    receive do
      {:asked, what, request} -> [{what, request} | asked()]
    after
      0 -> []
    end
  end

  defp posted, do: for({"POST " <> _path, request} <- asked(), do: request.body)

  test "is the site's code host, and signs in with its own kind of connection" do
    assert {:ok, GitHub} = Plugins.fetch(:coding_hosts, "github")
    assert Plugins.values(GitHub).connection_kind == "github"
    assert {:ok, GitHub.Token} = Plugins.fetch(:connection_kinds, "github")
  end

  test "each request names the API's version and who asks, with the token", ctx do
    stand!(%{"GET /user/repos" => []})
    assert {:ok, %{repositories: [], more?: false}} = GitHub.repositories(ctx.connection, "", 1)

    assert [{"GET /user/repos", %{headers: headers}}] = asked()
    assert headers["authorization"] == "Bearer " <> token()
    assert headers["x-github-api-version"] == "2026-03-10"
    assert headers["user-agent"] == "mishka-automation"
  end

  describe "the repositories of a token" do
    test "come a page at a time, the ones pushed to last first", ctx do
      stand!(%{
        "GET /user/repos" => fn %{query: query} ->
          case query["page"] do
            "1" -> for n <- 1..20, do: repository("octo-org/site-#{n}")
            "2" -> [repository("octo-org/site-21", %{"default_branch" => "trunk"})]
          end
        end
      })

      assert {:ok, %{repositories: first, more?: true}} =
               GitHub.repositories(ctx.connection, "", 1)

      assert length(first) == 20

      assert GitHub.repositories(ctx.connection, "", 2) ==
               {:ok,
                %{
                  repositories: [
                    %{
                      key: "octo-org/site-21",
                      name: "site-21",
                      url: "https://github.com/octo-org/site-21",
                      branch: "trunk"
                    }
                  ],
                  more?: false
                }}

      assert [{_, %{query: %{"sort" => "pushed", "per_page" => "20"}}}, _second] = asked()
    end

    test "are searched by name in any case, a page of what matches at a time", ctx do
      stand!(%{
        "GET /user/repos" => fn %{query: %{"page" => page}} ->
          for n <- 1..100,
              do: repository("octo-org/#{if rem(n, 5) == 0, do: "Shop"}-#{page}-#{n}")
        end
      })

      assert {:ok, %{repositories: first, more?: true}} =
               GitHub.repositories(ctx.connection, " shop ", 1)

      assert length(first) == 20
      assert Enum.all?(first, &(&1.key =~ "Shop"))

      assert {:ok, %{repositories: second}} = GitHub.repositories(ctx.connection, "shop", 2)
      assert first -- second == first
    end

    test "are read at most five hundred deep, and one written whole is asked for", ctx do
      stand!(%{
        "GET /user/repos" => fn %{query: %{"page" => page}} ->
          for n <- 1..100, do: repository("octo-org/a-#{page}-#{n}")
        end,
        "GET /repos/octo-org/old" => repository("octo-org/old")
      })

      assert {:ok, %{repositories: [], more?: false}} =
               GitHub.repositories(ctx.connection, "nowhere", 1)

      assert length(asked()) == 5

      assert {:ok, %{repositories: [%{key: "octo-org/old"}]}} =
               GitHub.repositories(ctx.connection, "octo-org/old", 1)
    end

    test "hold none whose name could lead a path elsewhere", ctx do
      stand!(%{"GET /user/repos" => [repository("octo-org/.."), repository("a/b/c"), %{}]})
      assert {:ok, %{repositories: []}} = GitHub.repositories(ctx.connection, "", 1)
    end
  end

  describe "the work of an issue" do
    setup do
      issue = %{
        "title" => "The cart is empty",
        "body" => nil,
        "html_url" => "https://github.com/#{key()}/issues/12",
        "comments" => 0,
        "author_association" => "MEMBER"
      }

      %{issue: issue, path: "GET /repos/#{key()}/issues/12"}
    end

    test "is read by its number or its address, with its comments", ctx do
      stand!(%{
        ctx.path => %{ctx.issue | "comments" => 2, "body" => "After a reload."},
        (ctx.path <> "/comments") => [
          %{"user" => %{"login" => "ana"}, "body" => "Me too.", "author_association" => "OWNER"},
          %{"user" => nil, "body" => "Same.", "author_association" => "COLLABORATOR"}
        ]
      })

      base = "https://93.184.215.14/#{key()}/issues/12"

      for reference <- ["12", " #12 ", String.replace(base, "http:", "https:") <> "#note"] do
        assert GitHub.work(ctx.connection, key(), reference) ==
                 {:ok,
                  %{
                    title: "The cart is empty",
                    body: "After a reload.",
                    url: "https://github.com/#{key()}/issues/12",
                    comments: [%{by: "ana", text: "Me too."}, %{by: "ghost", text: "Same."}],
                    outside?: false
                  }}
      end
    end

    test "is from outside when anybody in it does not belong to the repository", ctx do
      stranger = %{"user" => %{"login" => "x"}, "body" => "!", "author_association" => "NONE"}
      stand!(%{ctx.path => %{ctx.issue | "author_association" => "FIRST_TIMER"}})

      assert {:ok, %{outside?: true, body: "", comments: []}} =
               GitHub.work(ctx.connection, key(), "12")

      stand!(%{
        ctx.path => %{ctx.issue | "comments" => 1},
        (ctx.path <> "/comments") => [stranger]
      })

      assert {:ok, %{outside?: true}} = GitHub.work(ctx.connection, key(), "12")
    end

    test "holds the newest comments of a long one", ctx do
      stand!(%{
        ctx.path => %{ctx.issue | "comments" => 345},
        (ctx.path <> "/comments") => []
      })

      assert {:ok, _work} = GitHub.work(ctx.connection, key(), "12")
      assert for({_what, %{query: %{"page" => page}}} <- asked(), do: page) == ["3", "4"]
    end

    test "is never looked for in another repository or on another host", ctx do
      silent!()

      for reference <- [
            "https://93.184.215.14/octo-org/other/issues/12",
            "https://evil.example/#{key()}/issues/12",
            "12/../../../user",
            "0",
            "-3",
            "",
            "twelve"
          ] do
        assert GitHub.work(ctx.connection, key(), reference) ==
                 {:error, "Give the number of an issue of this repository, or its address."}
      end
    end
  end

  describe "a commit" do
    test "of a branch or a hash is answered with its tree", ctx do
      stand!(%{
        "GET /repos/#{key()}/branches/agent%2Ffix-12" => branch("agent/fix-12"),
        "GET /repos/#{key()}/git/commits/#{sha()}" => %{
          "sha" => sha(),
          "tree" => %{"sha" => tree()}
        }
      })

      for ref <- ["agent/fix-12", sha()],
          do:
            assert(
              GitHub.commit(ctx.connection, key(), ref) == {:ok, %{sha: sha(), tree: tree()}}
            )

      assert {:error, sentence} = GitHub.commit(ctx.connection, key(), "gone")
      assert sentence =~ words("no branch gone of #{key()}")
    end

    test "has the checks GitHub keeps as statuses", ctx do
      stand!(%{
        "GET /repos/#{key()}/commits/#{sha()}/status" => %{
          "state" => "failure",
          "statuses" => [
            %{
              "context" => "ci/test",
              "state" => "success",
              "target_url" => "https://ci.example/1"
            },
            %{"context" => "ci/lint", "state" => "pending", "target_url" => nil},
            %{"context" => "ci/docs", "state" => "failure", "target_url" => nil},
            %{"context" => "ci/e2e", "state" => "error", "target_url" => nil}
          ]
        }
      })

      assert {:ok, statuses} = GitHub.statuses(ctx.connection, key(), sha())
      assert hd(statuses) == %{name: "ci/test", state: :passed, url: "https://ci.example/1"}
      assert Enum.map(statuses, & &1.state) == [:passed, :waits, :failed, :failed]
    end
  end

  describe "a failure" do
    defp said(ctx, answer) do
      stand!(%{"GET /repos/#{key()}/branches/work" => answer})
      {:error, sentence} = GitHub.commit(ctx.connection, key(), "work")
      unmarked(sentence)
    end

    test "is one sentence a person can act on", ctx do
      reset = DateTime.utc_now() |> DateTime.add(600) |> DateTime.to_unix()

      at =
        reset
        |> DateTime.from_unix!()
        |> MishkaAutomation.SiteClock.text("%-d %b %Y, %H:%M", ctx.site.id)

      assert said(ctx, {401, %{"message" => "Bad credentials"}}) =~ "does not take this token"
      assert said(ctx, {404, %{"message" => "Not Found"}}) =~ "no branch work of #{key()}"
      assert said(ctx, {410, %{"message" => "Gone"}}) =~ "no branch work of #{key()}"
      assert said(ctx, {503, %{"message" => "Unicorn"}}) == "GitHub could not answer now (503)."

      assert said(
               ctx,
               {422,
                %{"message" => "Validation Failed", "errors" => [%{"message" => "No commits"}]}}
             ) ==
               "GitHub does not take it: No commits"

      assert said(
               ctx,
               {403, %{"message" => "Resource not accessible by personal access token"},
                %{"x-accepted-github-permissions" => "contents=read"}}
             ) ==
               "This token may not do that with branch work of #{key()}. It needs: contents=read."

      assert said(
               ctx,
               {403, %{"message" => "API rate limit exceeded"},
                %{"x-ratelimit-remaining" => "0", "x-ratelimit-reset" => to_string(reset)}}
             ) == "GitHub takes no more calls of this token until #{at}."

      for answer <- [
            {429, %{}, %{"retry-after" => "30"}},
            {429, %{}},
            {403, %{"message" => "You have exceeded a secondary rate limit."}}
          ],
          do: assert(said(ctx, answer) =~ "takes no more calls of this token until")

      assert said(ctx, "Welcome") =~ "does not speak as GitHub does"
      assert said(ctx, %{"name" => "work"}) =~ "does not know"
    end

    test "says why a connection may not be used", ctx do
      silent!()
      paused = MishkaAutomation.update_connection!(ctx.connection, %{paused: true}, opts(ctx))
      assert {:error, sentence} = GitHub.commit(paused, key(), "work")
      assert sentence =~ words(~s(The connection "Code" is paused))
    end

    test "holds nothing of the token, and neither does the log", ctx do
      log =
        capture_log(fn ->
          for status <- [401, 403, 404, 422, 429, 500],
              do: refute(said(ctx, {status, %{"message" => "no"}}) =~ token())

          stand!(%{"GET /repos/#{key()}/branches/work" => branch("work")})
          assert {:ok, commit} = GitHub.commit(ctx.connection, key(), "work")
          refute inspect(commit) =~ token()
        end)

      refute log =~ token()
    end
  end

  describe "a pull request" do
    test "opens as a draft into the repository's own branch, for the tree that was checked",
         ctx do
      stand!(ready())

      assert GitHub.propose(ctx.connection, key(), proposal()) ==
               {:ok, %{number: 7, url: "https://github.com/#{key()}/pull/7"}}

      calls = asked()

      assert Enum.map(calls, &elem(&1, 0)) == [
               "GET /repos/#{key()}",
               "GET /repos/#{key()}/branches/agent%2Ffix-12",
               "GET /repos/#{key()}/pulls",
               "POST /repos/#{key()}/pulls"
             ]

      assert {_post, %{body: body}} = List.last(calls)

      assert body == %{
               "title" => "The cart keeps its lines",
               "head" => "agent/fix-12",
               "base" => "main",
               "body" => "It lost them on a reload.",
               "draft" => true
             }
    end

    test "is not opened for anything but what was checked", ctx do
      stand!(ready())

      for tree <- [String.duplicate("c", 40), sha()] do
        assert {:error, sentence} =
                 GitHub.propose(ctx.connection, key(), proposal(%{tree: tree}))

        assert sentence =~ words("What was pushed to agent/fix-12 is not what the checks ran on")
      end

      for tree <- ["", nil, "main", String.slice(tree(), 0, 7)] do
        assert {:error, "The tree the checks ran on is missing" <> _why} =
                 GitHub.propose(ctx.connection, key(), proposal(%{tree: tree}))
      end

      assert posted() == []
    end

    test "is not opened for a branch the repository keeps for itself", ctx do
      held = %{
        "GET /repos/#{key()}" => repository(key(), %{"default_branch" => "trunk"}),
        "GET /repos/#{key()}/branches/release" => branch("release", %{"protected" => true})
      }

      stand!(ready(held))

      for {branch, base} <- [
            {"trunk", ""},
            {"trunk", "next"},
            {"main", "next"},
            {"master", ""},
            {"release", ""},
            {"next", "next"}
          ] do
        assert {:error, sentence} =
                 GitHub.propose(ctx.connection, key(), proposal(%{branch: branch, base: base}))

        assert sentence =~ words("#{branch} is a branch the repository keeps for itself")
      end

      assert posted() == []
    end

    test "takes no branch whose name is more than a name", ctx do
      silent!()

      for branch <- [
            "",
            "../main",
            "a..b",
            "-force",
            "refs/heads/x y",
            "a;rm",
            "a\nb",
            "x.lock",
            "owner:x",
            "a//b",
            "a/",
            String.duplicate("a", 201)
          ] do
        assert {:error, "A branch is named with" <> _rule} =
                 GitHub.propose(ctx.connection, key(), proposal(%{branch: branch}))
      end
    end

    test "waits for a person's word when the token may push", ctx do
      shown = [
        repository(key(), %{"allow_squash_merge" => true}),
        {200, repository(), %{"x-oauth-scopes" => "read:org, repo"}},
        {200, repository(), %{"x-oauth-scopes" => "public_repo"}}
      ]

      for answer <- shown do
        stand!(ready(%{"GET /repos/#{key()}" => answer}))
        assert {:error, sentence} = GitHub.propose(ctx.connection, key(), proposal())
        assert sentence =~ words("This token may push to #{key()}")
        assert posted() == []
      end

      said =
        MishkaAutomation.update_connection!(
          ctx.connection,
          %{options: %{"may_push" => true}},
          opts(ctx)
        )

      assert {:ok, %{number: 7}} = GitHub.propose(said, key(), proposal())
    end

    test "is the open one when the branch has it, and one another opened meanwhile", ctx do
      others = [pull("other", 3), pull("agent/fix-12", 4, sha(), "stranger/site")]

      stand!(ready(%{"GET /repos/#{key()}/pulls" => others ++ [pull("agent/fix-12", 5)]}))
      assert {:ok, %{number: 5}} = GitHub.propose(ctx.connection, key(), proposal())

      assert {_what, %{query: query}} =
               Enum.find(asked(), &match?({"GET /repos/octo-org/site/pulls", _request}, &1))

      assert query == %{"state" => "open", "head" => "octo-org:agent/fix-12", "base" => "main"}

      {:ok, turn} = Agent.start_link(fn -> [[], [pull("agent/fix-12", 6)]] end)

      stand!(
        ready(%{
          "GET /repos/#{key()}/pulls" => fn _request ->
            Agent.get_and_update(turn, fn [now | later] -> {now, later} end)
          end,
          "POST /repos/#{key()}/pulls" =>
            {422, %{"message" => "Validation Failed", "errors" => [%{"message" => "It exists"}]}}
        })
      )

      assert {:ok, %{number: 6}} = GitHub.propose(ctx.connection, key(), proposal())
    end

    test "that holds another commit than the one compared is not answered as done", ctx do
      moved = {201, pull("agent/fix-12", 7, String.duplicate("d", 40))}
      stand!(ready(%{"POST /repos/#{key()}/pulls" => moved}))

      assert {:error, sentence} = GitHub.propose(ctx.connection, key(), proposal())
      assert sentence =~ "The branch changed while its pull request was opened"
      assert sentence =~ "https://github.com/#{key()}/pull/7"
    end

    test "tells nobody and closes only the task's own issue", ctx do
      stand!(ready())

      written = %{
        title: "Fixes #99\nfor @ana",
        body: "Closes octo-org/other#1 <!-- @team --> ![x](https://evil.example/p.png)",
        issue: "#12"
      }

      assert {:ok, _opened} = GitHub.propose(ctx.connection, key(), proposal(written))
      assert [%{"title" => title, "body" => body}] = posted()

      refute title =~ "\n"
      for text <- [title, body], do: refute(text =~ ~r/@[a-z]/)
      refute title =~ "#9"
      refute body =~ ~r/<!|!\[|other#1/
      assert String.ends_with?(body, "\n\nCloses #12")
      assert length(Regex.scan(~r/closes/i, body)) == 1
    end

    test "takes no issue but a number or an address of the repository", ctx do
      silent!()

      for issue <- ["12, closes #13", "octo-org/other#1", "x"] do
        assert {:error, "Give the number of an issue" <> _rest} =
                 GitHub.propose(ctx.connection, key(), proposal(%{issue: issue}))
      end
    end

    test "is not opened under the old name of a renamed repository", ctx do
      moved =
        {301, %{"message" => "Moved Permanently"}, %{"location" => base() <> "/repositories/1"}}

      stand!(
        ready(%{
          "GET /repos/#{key()}" => moved,
          "GET /repositories/1" => repository("octo-org/shop")
        })
      )

      assert {:error, sentence} = GitHub.propose(ctx.connection, key(), proposal())
      assert unmarked(sentence) == "octo-org/site is octo-org/shop now. Name it so."
      assert posted() == []
    end

    test "is not said to be open when the token ends or GitHub asks to wait at the last call",
         ctx do
      for {answer, said} <- [
            {{401, %{"message" => "Bad credentials"}}, "does not take this token"},
            {{403, %{"message" => "You have exceeded a secondary rate limit."},
              %{"retry-after" => "60"}}, "takes no more calls of this token until"}
          ] do
        stand!(ready(%{"POST /repos/#{key()}/pulls" => answer}))
        assert {:error, sentence} = GitHub.propose(ctx.connection, key(), proposal())
        assert sentence =~ said
      end
    end

    test "is not opened in an archived repository, nor without a title", ctx do
      stand!(ready(%{"GET /repos/#{key()}" => repository(key(), %{"archived" => true})}))
      assert {:error, archived} = GitHub.propose(ctx.connection, key(), proposal())
      assert archived =~ words("#{key()} is archived")

      assert {:error, "A pull request needs a title."} =
               GitHub.propose(ctx.connection, key(), proposal(%{title: " \n"}))

      assert posted() == []
    end
  end
end
