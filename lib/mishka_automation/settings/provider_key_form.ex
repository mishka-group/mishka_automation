# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.ProviderKeyForm do
  @moduledoc """
  The key window of one model provider's page (#73, #264): one gervaz form over a resource with
  no table, with four faces the page opens it with (`defaults.face`):

    * `"key"`: "Add a key for <provider>", the API key and whether runs that start by themselves
      may use it;
    * `"address"`: "Add the address of your model", for a model you host or another
      OpenAI-compatible address: its address, the model's name there, a key if the address needs
      one (or one the site holds for that host, `held/1`) and, under a closed "More", the wire, the address it embeds at when that is another one of
      the same host, extra headers (never a secret) and the name of the session header;
    * `"replace"`: "Replace the key of <provider>", the new key and why (kept in the connection's
      history); a provider at an address of its own also changes its address there;
    * `"second"`: "Add a second key for <provider>": its name, what it is used for and the key.

  "Seal it and test" (and "Seal the key") saves through `MishkaAutomation.Settings.ProviderKeys.save/3`:
  the key is sealed as a connection of the site and linked to the provider, then the provider's
  conformance test starts. The row the form answers names the provider's slug, the connection's
  name and whether the test started (`tested`), and keeps what was typed but the key, so the
  window can open again with it. A refusal is one sentence under its field, and nothing is saved.
  A key the provider refused at its one listing call (or that could not be checked) is answered
  as a row with `refused`, its sentence: nothing is saved, and the window opens again with every
  field but the key.

  `defaults` also carries `kind`, the provider's kind, `key_label` (`:api`, the API key is needed; `:optional`, a key only if
  the address needs one), `addressed?` (the provider has an address of its own), `named?` (a
  provider added under its own name gets one, and so does the next one of its kind) and `wires` (`{label, value}` for the wire select,
  shown when there is more than one) and `held`, the site's connections a key may be
  (`MishkaAutomation.Settings.ProviderKeys.held/2`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Settings.{ProviderKeyForm, ProviderKeys, Providers}
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :provider_key
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field_order [
          :provider,
          :face,
          :name,
          :address,
          :model,
          :use,
          :held_key,
          :key,
          :address_key,
          :why,
          :unattended
        ]

        field :provider, :hidden
        field :face, :hidden

        field :name, :text do
          required true

          visible fn state ->
            state.defaults[:face] == "second" or
              (state.defaults[:face] == "address" and state.defaults[:named?] == true)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            span 2
          end
        end

        field :address, :text do
          required true

          visible fn state ->
            state.defaults[:face] in ["address", "replace"] and
              state.defaults[:addressed?] == true
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Address") end
            placeholder "https://models.internal.example/v1"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It must start with https://, or http:// for localhost. An address inside this network, localhost too, works only when the config of the server allows its host."
              )
            end

            span 2
          end
        end

        field :model, :text do
          required true
          visible fn state -> state.defaults[:face] == "address" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Model name at that address") end
            placeholder "qwen-coder-32b"
            span 2
          end
        end

        field :held_key, :select do
          default "new"
          visible fn state -> ProviderKeyForm.held(state) != [] end
          options &ProviderKeyForm.held_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Its key") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "This site has a key for this host already. Used here too, replacing it once changes it for both."
              )
            end

            span 2
          end
        end

        field :key, :password do
          required true

          visible fn state ->
            state.defaults[:key_label] == :api and not ProviderKeyForm.held?(state)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "API key") end
            placeholder fn -> dgettext("mishka_gervaz", "paste the key") end
            span 2
          end
        end

        field :address_key, :password do
          visible fn state ->
            state.defaults[:key_label] == :optional and not ProviderKeyForm.held?(state)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Key, if the address needs one") end
            placeholder fn -> dgettext("mishka_gervaz", "paste the key") end
            span 2
          end
        end

        field :why, :text do
          required true
          visible fn state -> state.defaults[:face] == "replace" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Why (kept in the history)") end
            placeholder fn -> dgettext("mishka_gervaz", "Rotated after a year") end
            span 2
          end
        end

        field :use, :select do
          default "spare"
          visible fn state -> state.defaults[:face] == "second" end

          options [
            {"A spare: only when the first is refused", "spare"},
            {"Only runs that start by themselves", "unattended"},
            {"Only runs that a person started", "attended"}
          ]

          ui do
            label fn -> dgettext("mishka_gervaz", "Use it for") end
          end
        end

        field :unattended, :toggle do
          default true
          visible fn state -> state.defaults[:face] != "second" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Runs that start by themselves may use it") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "When it is off, only a run that a person started may call this provider."
              )
            end

            span 2
          end
        end

        field :wire, :select do
          visible fn state -> match?([_, _ | _], state.defaults[:wires]) end
          options fn state -> state.defaults[:wires] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "It speaks") end
            span 2
          end
        end

        field :embeds_url, :text do
          ui do
            label fn -> dgettext("mishka_gervaz", "Address for search by meaning") end
            placeholder "https://models.internal.example/v1"
            description &ProviderKeyForm.embeds_text/1
            span 2
          end
        end

        field :headers, :key_list do
          options [
            [name: :name, type: :text, label: "Header", placeholder: "x-region"],
            [name: :value, type: :text, label: "Value", placeholder: "eu-west"]
          ]

          row_label :name

          ui do
            label fn -> dgettext("mishka_gervaz", "Extra headers") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Sent with every call. Never a secret: a key goes in the key above."
              )
            end

            add_label fn -> dgettext("mishka_gervaz", "Add a header") end
            span 2
          end
        end

        field :session_header, :text do
          ui do
            label fn -> dgettext("mishka_gervaz", "The session header's name") end
            placeholder "x-session-affinity"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "For a gateway that keeps a conversation on one server. Leave it empty when none is needed."
              )
            end

            span 2
          end
        end
      end

      # The needed fields first, "More" under them: gervaz draws the fields no group holds last.
      groups do
        group :needed do
          fields [
            :provider,
            :face,
            :name,
            :address,
            :model,
            :use,
            :held_key,
            :key,
            :address_key,
            :why,
            :unattended
          ]

          ui do
            columns 2
          end
        end

        group :more do
          fields [:wire, :embeds_url, :headers, :session_header]
          collapsible true
          collapsed true

          visible fn state ->
            state.defaults[:face] in ["address", "replace"] and
              state.defaults[:addressed?] == true
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "More") end
            columns 2
          end
        end
      end

      layout do
        columns 2
      end

      hooks do
        on_validate &ProviderKeyForm.named/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Seals a key of one model provider of the site as a connection and starts its test (the Provider page's key window)."

      accept [
        :provider,
        :face,
        :name,
        :address,
        :model,
        :held_key,
        :key,
        :address_key,
        :why,
        :use,
        :unattended,
        :wire,
        :embeds_url,
        :headers,
        :session_header
      ]

      manual MishkaAutomation.Settings.ProviderKeyForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :provider, :string, public?: true, allow_nil?: false
    attribute :face, :string, public?: true, allow_nil?: false, default: "key"
    attribute :name, :string, public?: true, constraints: [max_length: 40, trim?: true]
    attribute :address, :string, public?: true, constraints: [max_length: 2048, trim?: true]
    attribute :model, :string, public?: true, constraints: [max_length: 80, trim?: true]
    attribute :held_key, :string, public?: true, default: "new"
    attribute :key, :string, public?: true, sensitive?: true, constraints: [trim?: true]
    attribute :address_key, :string, public?: true, sensitive?: true, constraints: [trim?: true]
    attribute :why, :string, public?: true, constraints: [max_length: 500, trim?: true]
    attribute :use, :string, public?: true, default: "spare"
    attribute :unattended, :boolean, public?: true, default: true
    attribute :wire, :string, public?: true
    attribute :embeds_url, :string, public?: true, constraints: [max_length: 2048, trim?: true]
    attribute :headers, {:array, :map}, public?: true, default: []
    attribute :session_header, :string, public?: true, constraints: [max_length: 80, trim?: true]

    attribute :slug, :string do
      public? true
      description "The slug of the provider the key was saved for: the page moves to it."
    end

    attribute :connection_name, :string do
      public? true
      description "The name of the connection that holds the key."
    end

    attribute :tested, :boolean do
      public? true
      default false
      description "The provider's conformance test started after the save."
    end

    attribute :unlisted, :boolean do
      public? true
      default false
      description "The address gives no list of its models, so each is added by its id."
    end

    attribute :refused, :string do
      public? true

      description "Why the key was not sealed: the provider refused it, or it could not be checked. Nothing was saved."
    end
  end

  @doc """
  The form's `on_validate`: the name of a provider added at an address follows the address's host
  (`MishkaAutomation.Settings.Providers.host/1`) while the person has typed none of their own, and is
  empty while that is no whole address.

  A browser that sends one key after another sends the name as it stood before the last answer came, so
  a change of another field takes the name the form holds, not the one sent with it.
  """
  @spec named(map(), map()) :: map()
  def named(%{"_target" => ["form", "name"]} = params, _state), do: params

  def named(%{"form" => %{"name" => sent, "address" => typed} = form} = params, state) do
    before = state |> FormState.value(:address, "") |> named_after()
    host = named_after(typed)

    name =
      case held_name(params, sent, state) do
        "" -> host || ""
        ^before -> host || ""
        own -> own
      end

    %{params | "form" => %{form | "name" => name}}
  end

  def named(params, _state), do: params

  # A form that heard no change yet, a reconnected page's too, holds nothing newer than what was sent.
  defp held_name(%{"_target" => _field}, _sent, %{form: %{params: held}} = state)
       when held != %{},
       do: FormState.value(state, :name, "")

  defp held_name(_params, sent, _state), do: sent

  # The name of a provider at `address`, nil while that is not a whole address; one that still waits for
  # its port is.
  defp named_after(address) do
    address = address |> String.trim() |> String.trim_trailing(":")

    case ProviderKeys.address?(address) do
      true -> address |> Providers.host() |> String.slice(0, 40)
      false -> nil
    end
  end

  @doc """
  The connections the window offers as the key of the address typed in it: with the face `"address"`,
  those of `defaults.held` that may be sent there (`MishkaAutomation.Settings.ProviderKeys.held_for/2`).
  """
  @spec held(map()) :: [MishkaAutomation.Connection.t()]
  def held(%{defaults: %{face: "address", held: [_ | _] = held}} = state),
    do: ProviderKeys.held_for(held, state |> FormState.value(:address, "") |> String.trim())

  def held(_state), do: []

  @doc "Whether one of `held/1` is picked, so no key is asked for."
  @spec held?(map()) :: boolean()
  def held?(state) do
    picked = FormState.value(state, :held_key, "new")
    state |> held() |> Enum.any?(&(&1.id == picked))
  end

  @doc "The choices of its key: paste one, or one of `held/1` by its name."
  @spec held_options(map()) :: [{String.t(), String.t()}]
  def held_options(state) do
    [{dgettext("mishka_gervaz", "Another key, pasted here"), "new"}] ++
      Enum.map(held(state), &{to_string(&1.name), &1.id})
  end

  @doc """
  The line under "Address for search by meaning": where it embeds while the field is empty, from the
  address and the wire in the form.
  """
  @spec embeds_text(map()) :: String.t()
  def embeds_text(state) do
    wire = FormState.value(state, :wire, nil)
    address = FormState.value(state, :address, nil)

    case known_address(state.defaults[:kind], wire, address) do
      known when is_binary(known) ->
        dgettext(
          "mishka_gervaz",
          "Where it turns text into vectors, on the same host. Empty: {$address}.",
          address: known
        )

      _none ->
        dgettext(
          "mishka_gervaz",
          "Where it turns text into vectors, when that is another address on the same host. It speaks the OpenAI wire. Empty: the address above."
        )
    end
  end

  # What the kind's plugin knows of the service at `address`.
  defp known_address(kind, "anthropic", address) when is_binary(kind) do
    with {:ok, module} <- Plugins.fetch(:model_providers, kind),
         true <- function_exported?(module, :embeds_at, 1) do
      module.embeds_at(%{wire: :anthropic, base_url: address})
    else
      _none -> nil
    end
  end

  defp known_address(_kind, _wire, _address), do: nil
end

defmodule MishkaAutomation.Settings.ProviderKeyForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.ProviderKeyForm` for its site
  (`MishkaAutomation.Helpers.FormSite`) through `MishkaAutomation.Settings.ProviderKeys.save/3`;
  answers the form's row without the key.
  """
  use Ash.Resource.ManualCreate

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Settings.ProviderKeys

  @typed [
    :provider,
    :face,
    :name,
    :address,
    :model,
    :held_key,
    :key,
    :address_key,
    :why,
    :use,
    :unattended,
    :wire,
    :embeds_url,
    :headers,
    :session_header
  ]

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    typed = Map.new(@typed, &{&1, Ash.Changeset.get_attribute(changeset, &1)})

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, saved} <- ProviderKeys.save(actor, site_id, typed) do
      {:ok, answered(changeset, typed, saved)}
    else
      {:error, {:key_refused, sentence}} ->
        {:ok, answered(changeset, typed, %{refused: sentence})}

      {:error, [_ | _] = refusals} ->
        {:error,
         Ash.Error.Invalid.exception(
           errors:
             Enum.map(refusals, fn {field, sentence} ->
               InvalidAttribute.exception(field: field, message: sentence)
             end)
         )}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  # What was typed, but the keys, with what the save did.
  defp answered(changeset, typed, saved) do
    row =
      typed
      |> Map.drop([:key, :address_key])
      |> Map.merge(%{
        id: Ash.UUID.generate(),
        slug: nil,
        connection_name: nil,
        tested: false,
        unlisted: false
      })
      |> Map.merge(saved)

    struct(changeset.resource, row)
  end
end
