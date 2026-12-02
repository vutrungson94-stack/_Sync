# ADR-0006 — Third-party plugins are signed and isolated

- **Status:** Accepted
- **Date:** 2026-11-26
- **Supersedes:** none

## Context

`plugins.pluginPaths` lets an operator load PowerShell modules from outside the
tool root. Those modules are arbitrary code executed during `gsync`, in a
process that holds git credentials, environment keys and the sync state. An
unsigned or tampered plugin could read secrets or mutate the working tree
without any gate noticing. Contract validation (`ApiVersion`, `Provides` /
`Requires`) proves shape, not provenance.

## Decision

1. `Modules/PluginSecurity.psm1` verifies an RSA-SHA256 signature over the raw
   bytes of each plugin module. A trusted public key comes from
   `plugins.trustedPublicKeys` or `GSYNC_PLUGIN_PUBLIC_KEYS`; no private key is
   ever stored in the repository.
2. `plugins.requireSignature = true` is **fail-closed**: with no trusted key,
   or with a missing/invalid signature, the plugin is not executed and the
   gate reports a finding. Default stays `false` so existing installs keep
   working.
3. Any plugin loaded from outside the shipped `Plugins/` directory is marked
   `External` and is **always** executed in a child job (`-Isolation job`),
   even when `plugins.isolation` is left at `none`.

## Consequences

- Positive: arbitrary code from an external path no longer shares the sync
  process's environment; tampering is detectable without a shared secret.
- Negative: signing is operator work (key management, `.sig` files). It is
  deliberately opt-in for that reason.
- Scope: signatures cover the module bytes only, not its transitive dependencies
  or sibling files. A future ADR must be written if that boundary changes.

## Evidence that forced the decision

`Tests/PluginSecurity.Tests.ps1` generates a keypair, signs a fixture plugin,
then falsifies both a tampered module and a configuration with no trusted key.
CI runs it on both pwsh and Windows PowerShell 5.1 (10/10 jobs green, run #123).
