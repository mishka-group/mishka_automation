# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ConnectionSetup do
  @moduledoc """
  What `MishkaAutomation.Connection`'s `:create` and `:update` check and fill from what was typed:

    * `kind` names a registered `MishkaAutomation.ConnectionKind`, and `options` are built with the
      kind's own settings, keeping only what it declares;
    * a kind that is sent needs a `base_url` with a host, kept without its trailing `/`; an address
      or a secret that is typed needs https (`MishkaAutomation.Connection.Address`). One that is
      never sent keeps none;
    * the `secret` argument, 8 to 4096 bytes, is sealed into `sealed_secret`
      (`MishkaAutomation.Resources.Actions.Sign.seal/1`); a create needs one, an update without one keeps the
      saved secret, unless its address moves to another host: then the secret is typed again. One
      that did not come whole is refused (`MishkaAutomation.Connection.Secret`);
    * a new secret, address, kind or option is not tested yet, whatever the last test or call said;
    * another address or kind is not one the site trusts yet (`MishkaAutomation.Guard.Trusted`);
    * `ends_in` sets `ends_at` ("never", or 30, 90 or 365 days from now; "keep" changes nothing);
    * `paused` switches it off or on.

  Each refusal is one sentence under its field. A form that asks for a key passes
  `context: %{secret_noun: :key}`, and the sentences about the secret say "key" instead; `secret_hosts`
  there are hosts that take it over plain http.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidArgument
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Connection.{Address, Secret}
  alias MishkaAutomation.{Plugins, Shapes}
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.Resources.Changes.Trust
  alias MishkaAutomation.StepType.Net

  @days %{"30" => 30, "90" => 90, "365" => 365}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> kind()
    |> secret()
    |> ends()
    |> paused()
    |> untested()
    |> untrusted()
  end

  # The trust of the site is in the place it was given for.
  defp untrusted(changeset) do
    case Changeset.changing_attribute?(changeset, :base_url) or
           Changeset.changing_attribute?(changeset, :kind) do
      true -> Trust.off(changeset)
      false -> changeset
    end
  end

  # What the last test or call said was of another secret, or of another place.
  defp untested(changeset) do
    [:sealed_secret, :base_url, :kind, :options]
    |> Enum.any?(&Changeset.changing_attribute?(changeset, &1))
    |> case do
      true ->
        Changeset.force_change_attributes(changeset, %{
          taken_at: nil,
          refused_at: nil,
          failed_at: nil,
          failed_why: nil
        })

      false ->
        changeset
    end
  end

  defp kind(changeset) do
    case Plugins.fetch(:connection_kinds, Changeset.get_attribute(changeset, :kind)) do
      {:ok, module} ->
        info = module.info()
        changeset |> options(info.settings) |> base_url(info.sends?)

      :error ->
        refuse(changeset, :kind, gettext("Choose how it signs in."))
    end
  end

  defp options(changeset, nil), do: Changeset.force_change_attribute(changeset, :options, %{})

  defp options(changeset, settings) do
    typed = Changeset.get_attribute(changeset, :options) || %{}

    case settings.builder(typed) do
      {:ok, built} ->
        Changeset.force_change_attribute(changeset, :options, Shapes.to_data(built))

      {:error, [%{message: message} | _rest]} ->
        refuse(changeset, :options, message)

      {:error, _errors} ->
        refuse(changeset, :options, gettext("These answers are not right for this kind."))
    end
  end

  defp base_url(changeset, false),
    do: Changeset.force_change_attribute(changeset, :base_url, nil)

  defp base_url(changeset, true) do
    typed = changeset |> Changeset.get_attribute(:base_url) |> trimmed()

    case Net.web_url?(typed) do
      true ->
        changeset
        |> Changeset.force_change_attribute(:base_url, String.trim_trailing(typed, "/"))
        |> encrypted()

      false ->
        refuse(
          changeset,
          :base_url,
          gettext("An address like https://api.shipping.example, where it may be sent.")
        )
    end
  end

  # A connection saved before this was asked may still be paused, renamed or ended.
  defp encrypted(changeset) do
    typed? =
      Changeset.changing_attribute?(changeset, :base_url) or
        is_binary(trimmed(Changeset.get_argument(changeset, :secret)))

    changeset
    |> Changeset.get_attribute(:base_url)
    |> Address.check(Map.get(changeset.context, :secret_hosts, []))
    |> case do
      {:error, sentence} when typed? -> refuse(changeset, :base_url, sentence)
      _kept -> changeset
    end
  end

  defp secret(changeset) do
    noun = Map.get(changeset.context, :secret_noun, :secret)

    case {trimmed(Changeset.get_argument(changeset, :secret)), changeset.action_type} do
      {nil, :create} ->
        refuse(changeset, :secret, said(noun, :missing), :argument)

      {nil, :update} ->
        same_host(changeset, noun)

      {typed, _type} when byte_size(typed) < 8 ->
        refuse(changeset, :secret, said(noun, :short), :argument)

      {typed, _type} when byte_size(typed) > 4096 ->
        refuse(changeset, :secret, said(noun, :long), :argument)

      {typed, _type} ->
        case Secret.broken(typed, noun, noun == :key or token?(changeset)) do
          nil -> Changeset.force_change_attribute(changeset, :sealed_secret, Sign.seal(typed))
          sentence -> refuse(changeset, :secret, sentence, :argument)
        end
    end
  end

  defp token?(changeset) do
    case Plugins.fetch(:connection_kinds, Changeset.get_attribute(changeset, :kind)) do
      {:ok, module} -> Plugins.values(module).token?
      :error -> false
    end
  end

  # A saved secret stays with the host it was typed for: another host asks for it again.
  defp same_host(%{data: %{base_url: from} = saved} = changeset, noun) when is_binary(from) do
    with to when is_binary(to) <- Changeset.get_attribute(changeset, :base_url),
         {:error, :other_host, _sentence} <- Sign.address_of(saved, to) do
      refuse(changeset, :secret, said(noun, :moved), :argument)
    else
      _same -> changeset
    end
  end

  defp same_host(changeset, _noun), do: changeset

  # A form that asks for a key (the Provider page's) says "key" where every other kind says
  # "secret": `context: %{secret_noun: :key}`.
  defp said(:key, :missing), do: gettext("Paste the key.")
  defp said(:key, :short), do: gettext("This looks too short for a key.")
  defp said(:key, :long), do: gettext("This is too long for a key.")
  defp said(:key, :moved), do: gettext("The address is another one now. Paste its key again.")
  defp said(_secret, :missing), do: gettext("Paste the secret.")
  defp said(_secret, :short), do: gettext("This looks too short for a secret.")
  defp said(_secret, :long), do: gettext("This is too long for a secret.")

  defp said(_secret, :moved),
    do: gettext("The address is another one now. Paste its secret again.")

  defp ends(changeset) do
    case Changeset.get_argument(changeset, :ends_in) do
      "never" ->
        Changeset.force_change_attribute(changeset, :ends_at, nil)

      days when is_map_key(@days, days) ->
        ends_at = DateTime.add(DateTime.utc_now(), @days[days], :day)
        Changeset.force_change_attribute(changeset, :ends_at, ends_at)

      _keep ->
        changeset
    end
  end

  defp paused(changeset) do
    case {Changeset.get_argument(changeset, :paused), changeset.data.paused_at} do
      {true, nil} -> Changeset.force_change_attribute(changeset, :paused_at, DateTime.utc_now())
      {false, _when} -> Changeset.force_change_attribute(changeset, :paused_at, nil)
      _same -> changeset
    end
  end

  defp trimmed(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      kept -> kept
    end
  end

  defp trimmed(_value), do: nil

  defp refuse(changeset, field, message, kind \\ :attribute)

  defp refuse(changeset, field, message, :attribute),
    do: Changeset.add_error(changeset, InvalidAttribute.exception(field: field, message: message))

  defp refuse(changeset, field, message, :argument),
    do: Changeset.add_error(changeset, InvalidArgument.exception(field: field, message: message))
end
