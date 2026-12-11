defmodule Aikido.AI.Proxy.Target do
  @moduledoc "One explicitly supplied provider target with reference-only authentication."
  use Ash.TypedStruct

  typed_struct do
    field :weight, :integer do
      description "Relative share of new sticky sessions; zero drains new assignments without moving existing sessions."
      default 1
      allow_nil? false
      constraints min: 0, max: 1_000_000
    end

    field :id, :atom do
      description "Stable target identity within this configuration."
      allow_nil? false
    end

    field :model, :string do
      description "Native provider:model identifier."
      allow_nil? false
    end

    field :credentials, Aikido.AI.Proxy.CredentialReference do
      description "Reference resolved immediately before this target is dispatched."
      allow_nil? false
    end

    field :options, {:array, :tuple} do
      description "Non-secret generation options scoped to this target."
      default []
      allow_nil? false
      constraints items: [fields: [key: [type: :atom], value: [type: :term]]]
    end

    field :enabled?, :boolean do
      description "Whether this target may be selected."
      default true
      allow_nil? false
    end

    field :capabilities, {:array, :atom} do
      description "Explicit compatible capabilities supplied by the application."
      default []
      allow_nil? false
    end

    field :capacity_group, :atom do
      description "Shared request-local quota identity; nil isolates this target."
    end
  end
end
