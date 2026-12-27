# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ShippedMessagesTest do
  @moduledoc """
  Every text that ships is a message gettext can read (MF2): in one that isn't, a brace of its own is
  not escaped, and each draw of it logs a warning and shows it unfilled. That is the texts of the code
  and its templates, those the forms declare, and what a step's or a template's form asks.
  """
  use ExUnit.Case, async: false

  alias Localize.Gettext.Interpolation
  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Helpers.AsIs
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Template.Page.AnswersForm
  alias MishkaGervaz.Messages
  alias MishkaGervaz.Resource.Info.Form

  @call ~r/\b(?:d|n|dn)?gettext(?:_noop)?\(/

  # A site's catalog, which reads MF2, as the CMS sets it.
  setup do
    Application.put_env(:mishka_gervaz, :gettext_backend, MishkaCmsCore.Gettext)
    on_exit(fn -> Application.delete_env(:mishka_gervaz, :gettext_backend) end)
  end

  defp unread(texts) do
    for {where, text} <- texts,
        match?({:error, _why}, Localize.Message.parse(Interpolation.mf2_source(text))),
        uniq: true,
        do: {where, text}
  end

  # The gettext calls written in `source`, code or template: each read from its name to the bracket
  # that ends it.
  defp calls(source) do
    for [{at, _length}] <- Regex.scan(@call, source, return: :index),
        {name, _meta, args} <- [call(binary_part(source, at, byte_size(source) - at))],
        text <- args |> own(name) |> Enum.map(&text/1),
        is_binary(text),
        do: text
  end

  defp call(rest) do
    rest
    |> :binary.matches(")")
    |> Enum.find_value(fn {end_at, 1} ->
      case Code.string_to_quoted(binary_part(rest, 0, end_at + 1), emit_warnings: false) do
        {:ok, call} -> call
        {:error, _not_the_end} -> nil
      end
    end)
  end

  defp own([_domain | args], name)
       when name in [:dgettext, :dgettext_noop, :dngettext, :dngettext_noop],
       do: args

  defp own(args, _name), do: args

  defp text(text) when is_binary(text), do: text

  defp text({:<>, _meta, [left, right]}) do
    with left when is_binary(left) <- text(left),
         right when is_binary(right) <- text(right),
         do: left <> right
  end

  defp text({:sigil_s, _meta, [{:<<>>, _inner, [text]}, []]}), do: Macro.unescape_string(text)
  defp text({:sigil_S, _meta, [{:<<>>, _inner, [text]}, []]}), do: text
  defp text(_read_as_it_runs), do: nil

  test "every text the code and its templates hand to gettext is one" do
    texts =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          text <- path |> File.read!() |> calls(),
          # The dots of an example in the docs.
          text != "...",
          do: {path, text}

    assert length(texts) > 10_000
    assert Enum.any?(texts, fn {path, _text} -> Path.extname(path) == ".heex" end)
    assert unread(texts) == []
  end

  test "a brace of its own is found in code, in a template and in a sigil" do
    source = ~S"""
    <p title={gettext("Such as {}")}>{gettext("Fine, (really) {$name}", name: @name)}</p>
    dgettext("mishka_gervaz", ~s({"a": 1}))
    """

    assert unread(Enum.map(calls(source), &{"here", &1})) ==
             [{"here", "Such as {}"}, {"here", ~s({"a": 1})}]
  end

  test "every text a form declares is one" do
    texts =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          field <- Form.fields(resource),
          text <- declared(field),
          do: {{resource, field.name}, text}

    assert length(texts) > 10
    assert unread(texts) == []
  end

  # The words of a field and of the fields nested in it.
  defp declared(field) do
    words = for {_name, text} <- ui(field[:ui]), is_binary(text), do: text
    words ++ Enum.flat_map(field[:nested_fields] || [], &declared/1)
  end

  defp ui(nil), do: []
  defp ui(ui), do: ui |> Map.new() |> Map.delete(:__struct__)

  test "what a step's Setup and a template's questions show as a default is one" do
    steps =
      for module <- Plugins.all(:step_types),
          settings = Plugins.values(module).settings,
          key <- Typed.setup_keys(%{step_type: module, settings_module: settings}),
          do: {module, key}

    templates =
      for module <- Plugins.all(:templates),
          name = Plugins.key(module),
          key <- AnswersForm.keys(%{template: name}) ++ AnswersForm.more_keys(%{template: name}),
          do: {module, key}

    texts =
      for {module, key} <- steps ++ templates,
          is_binary(key[:placeholder]),
          do: {{module, key[:name]}, key[:placeholder]}

    assert steps != [] and templates != []
    assert unread(texts) == []

    headers = {MishkaAutomation.StepType.Http, :headers}
    assert Messages.translate_text(Map.new(texts)[headers]) == "{}"
  end

  test "a text of data is drawn as it is" do
    for text <- [
          "{}",
          ~s({"source": "shop"}),
          "{{input.email}}",
          ~S(C:\shop),
          ".env",
          "Plain",
          ""
        ],
        do: assert(Messages.translate_text(AsIs.message(text)) == text)
  end
end
