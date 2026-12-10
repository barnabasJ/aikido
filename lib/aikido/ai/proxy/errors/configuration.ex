defmodule Aikido.AI.Proxy.Errors.Configuration do
  @moduledoc "Proxy configuration rejection without credential values or raw inputs."
  use Splode.Error, fields: [:reason], class: :invalid

  def message(%{reason: :retry_policy_conflict}),
    do:
      "Proxy.Policy owns retries. Remove transport and outer retry options from the proxy request."

  def message(%{reason: :invalid_options}),
    do:
      "Proxy options must be supported non-secret generation data. Supply credentials through a resolver reference or standalone inline_credentials."

  def message(%{reason: :cross_provider_history_not_supported}),
    do:
      "Cross-provider fallback cannot convert provider-specific history or signed reasoning. Supply a compatible native history."

  def message(%{reason: :cross_provider_options_not_supported}),
    do:
      "Put provider-specific options on individual targets when configuring more than one provider."

  def message(_),
    do:
      "Proxy configuration requires unique explicit targets, a bounded policy and module-based non-secret credential references."
end
