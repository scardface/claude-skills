# claude-skills

A collection of Claude Code skills by [@scardface](https://github.com/scardface).

## Skills

### model-router
Automatically classifies every request and picks the right Claude model (Haiku / Sonnet / Opus) and effort level (Low / Medium / High) before responding. Routes subagents to cheaper models for grunt work so Opus is only used where it matters.

## Install

```bash
/plugin marketplace add github:scardface/claude-skills
/plugin install model-router@claude-skills
```
