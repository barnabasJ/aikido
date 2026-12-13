# Architecture documentation change: implementation source links

## Reason and exact change

The run-deadline architecture page includes framework implementation callbacks
and internal functions in its call chains. These functions have no generated API
entries. ExDoc reported ten hidden-function references when it first built the
registered page.

Link those ten references to the eight matching public source definitions at
commit `f4259333a3ab1ae952127e209f437be579e2cdab`. Keep the exact callable
names, arities and call-chain prose. Keep normal API autolinks for the other
references. No runtime, visibility annotation or documentation-warning setting
changes.

## Source and version verification

Checked ExDoc 0.40.3 from `mix.lock` against its public `v0.40.3` source at
`07a6abc805e98247d16eed02a49f6970d0440760`.
`ExDoc.Autolink` warns for hidden function references. The explicit-link branch
of `ExDoc.Language.Elixir` preserves the supplied URL and link text instead of
resolving the link text as an API reference.

Checked each linked definition and line in the pinned Aikido source. The public
CI run `49044563007`, Documentation job `150858699711`, reported these hidden
references against the parent commit. This is a new failure after registration
of the architecture page, rather than a repeated missing-file warning.

## Review outcome and verification limits

Source self-review confirms that all ten reported references link to existing
source definitions. The public call chains and behavior descriptions remain
unchanged. Independent review remains pending. No compiler, formatter, test or
documentation build ran for this repair. The strict documentation CI result for
the changed head remains required.
