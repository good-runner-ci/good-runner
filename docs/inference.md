# Shared inference

Status: design. Build after the CI providers.

## What it is

A donor's machine runs an open-weight model. An open-source project's CI job, or a bot it runs, sends it requests through goodrunner.dev and gets answers back. The API is OpenAI-compatible, so existing tools work by changing a base URL.

It serves advisory work: review comments, issue triage, release-note and doc drafts.

## What it is not

- Not private. **The donor's machine sees every prompt and every answer.** Public repositories only, never secrets.
- Not trustworthy output. A donor can return wrong or hostile text and we cannot prove otherwise on hardware we do not control. Nothing that commits, merges, runs commands or sends messages may act on it unattended.
- Not one big model split across strangers. Each request runs whole on one machine. Splitting layers across the internet is slow and leaks more.

## Shape

```
CI job --HTTPS, job-scoped key--> coordinator --over the agent's own outbound connection--> donor agent --loopback--> model server
```

- The donor opens no port. The agent already talks outward only.
- The model server runs directly on the computer, not in a job VM, so it can use the graphics chip. It takes requests, which are data; it runs no code from them.
- Keys are minted per job, limited to that repo, capped in tokens and time, and dead when the job ends.
- The coordinator streams through and stores counts, never prompts or answers.

## Donor controls

Off by default. The donor turns it on separately from CI jobs, picks which models, how much memory they may use, which hours, and which repos. The menu bar shows when a request is being served. The existing pause stops it at once.

## Matching and limits

A model is named by family, size and quantization. A request goes only to a machine that has it loaded or can load it within its memory limit. No machine means a fast, plain "no capacity" error, never a silent smaller model. There is no promise of speed or availability.

## Checking donors

Canary prompts with known answers, and the same request sometimes sent to two machines, catch broken or lazy hosts. Neither stops a deliberate attacker who behaves on the checks. That limit is stated to maintainers.

## Prior art

[AI Horde](https://www.aihorde.net/contribute/workers) runs volunteer text and image workers. [Petals](https://github.com/bigscience-workshop/petals) splits one model across volunteers and [warns against sending it sensitive data](https://github.com/bigscience-workshop/petals/wiki/Security%2C-privacy%2C-and-AI-safety).

## Slices

1. One model server on one Mac, one repo, a job calls it through the coordinator and prints the answer.
2. Donor controls, menu bar state and limits.
3. Per-job keys for maintainers, usage on the activity page, Windows and Linux.

## Open before building

- **Which model server.** Candidates are llama.cpp, Ollama and MLX. It is a new dependency and needs the owner's approval.
- **Model licences.** Offer only models whose licence allows serving others.
- **Abuse.** Donors answer for what their machine generates. Decide the usage rules and how a donor or project is cut off.
