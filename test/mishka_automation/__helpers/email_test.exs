# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.EmailTest do
  @moduledoc """
  The shared email helpers give every notice Automation emails one shape: a link on the site's own
  address (or the bare path when the site is not known), and a body whose text can never become
  markup.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Helpers.Email

  doctest MishkaAutomation.Helpers.Email

  describe "address/2" do
    test "a known site's host gives the absolute address of the path" do
      assert Email.address({:ok, %{host: "shop.example.com"}}, "/admin/x") ==
               MishkaCmsCore.Helpers.site_url("shop.example.com", "/admin/x")
    end

    test "a site not known, or with no host, gives the path alone" do
      assert Email.address({:error, :not_found}, "/admin/x") == "/admin/x"
      assert Email.address({:ok, %{host: nil}}, "/admin/x") == "/admin/x"
      assert Email.address({:ok, %{host: ""}}, "/admin/x") == "/admin/x"
    end
  end

  describe "html/3" do
    test "the text and the link's words are escaped, so a name can never become markup" do
      html =
        Email.html(~s|<script>alert("x")</script> & co|, "https://a.test/?a=1&b=\"2\"", "<b>")

      refute html =~ "<script>"
      refute html =~ "<b>"
      assert html =~ "&lt;script&gt;"
      assert html =~ "&amp; co"
      assert html =~ ~s(href="https://a.test/?a=1&amp;b=&quot;2&quot;")
    end

    test "a value that is not text is written as text" do
      assert Email.html(:held, "/x", 42) =~ "held"
    end
  end

  describe "text/3" do
    test "the plain text has the words, then the link's words and the address" do
      assert Email.text("Run #4 failed.", "https://a.test/r", "Open the run") ==
               "Run #4 failed.\n\nOpen the run: https://a.test/r\n"
    end
  end
end
