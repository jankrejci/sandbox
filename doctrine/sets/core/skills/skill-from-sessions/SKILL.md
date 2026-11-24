---
name: skill-from-sessions
description: Find instructions the user keeps repeating across past sessions and draft skills or rules that would make repeating them unnecessary. Use when the user asks to mine their sessions, to learn from past conversations, or to turn their habits into skills.
disable-model-invocation: true
---

# Skill from sessions

An instruction the user has typed in five sessions is a skill that
does not exist yet. This skill finds those instructions in the saved
transcripts and drafts the missing skills. Nothing is installed
without the user's approval.

## Where the transcripts are

The agent saves each session as a transcript on disk, usually one
JSON Lines file per session with one event per line. Where the files
are depends on the agent, so find the place in its documentation or
ask the user. Do not guess a path.

Ask the user for the scope if they did not give one: this project or
all projects, and how far back. Default to this project and the last
30 days.

## Extract only what the user typed

Read the user's own words and nothing else. Do not read assistant
turns, tool calls or tool results: they are large, and they show what
the agent did, not what the user wanted.

```
jq -r '
  select(.type == "user" and (.isMeta | not) and (.isSidechain | not))
  | .message.content
  | if type == "string" then .
    else (map(select(.type == "text") | .text) | join("\n")) end
  | select(length > 0)
' <session file>
```

Run it over the files with a shell loop and write the result to a
scratch file, one block per session with the session's date. Work
from that file. Never load a raw transcript into your context.

Leave out what the user did not write: text inside
`<system-reminder>` and similar tags, command output, pasted logs,
and slash-command expansions. If the field names above do not match
the files you find, look at the keys of one line with `jq -c 'keys'`
and adjust; do not guess.

## Find the repeats

Look for the same instruction in different sessions. The words will
differ; the request is the same. Signals:

- corrections: "no, do not", "I said", "again", "as always", "stop
  doing"
- standing preferences: "always", "never", "from now on", "every
  time"
- the same procedure spelled out step by step more than once
- the same question about the project asked in several sessions

Count sessions, not messages. Three repeats in one session are one
frustrated afternoon. An instruction seen in three or more sessions
is a candidate. One seen twice is a candidate only when it was a
correction both times.

Drop a candidate when:

- an existing skill, rule or `CLAUDE.md` line already covers it. Then
  the finding is that the existing text is not working; report that
  instead.
- it was about one task and will not come back.
- later sessions contradict it. Take the newest as the user's view.

## Decide the form

| The instruction is | Draft |
|---|---|
| A procedure with steps, started on request | A skill |
| A constraint on how code in some files is written | A path-scoped rule |
| One fact or preference that always applies | A line for `CLAUDE.md` |
| A command that should run on an event, every time | A hook; describe it and leave the setup to the user |

Prefer the smallest form. Most candidates are one line, not a skill.

## Present, then write

Show the candidates before writing any file:

```
1. <name> (<form>): seen in <count> sessions, <first date> to <last date>
   "<the user's shortest clear quote>"
   Would say: <one sentence>
```

Quote the user exactly. If a quote holds a secret, a name or
anything private, leave it out and describe the instruction instead.

Write only the candidates the user approves. Write each draft in the
user's own terms, with the reason they gave when they gave one, and
no longer than the instructions it replaces. Put a draft in the
project's own `.claude/` directory, not among the synced files. If
the instruction would help every project, say so; it belongs in the
shared doctrine repository as a change there.

Finish with the list of files written and the candidates the user
turned down, so the next run does not offer them again.
