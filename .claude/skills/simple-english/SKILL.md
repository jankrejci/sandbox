---
name: simple-english
description: Write new user-facing prose in a controlled, simple English that a reader gets on the first pass. Use for documentation, READMEs, runbooks, error messages, help text, log lines a person acts on and release notes, and when the user asks for simpler or clearer wording.
---

# Simple English

This is a controlled language: a small set of sentence forms and one
word for one meaning. The reader is capable, busy and new to the
subject, and may not be a native speaker. The text is right when that
reader never goes back to read a sentence again.

Do not say that a text conforms to a published standard. These rules
follow the shape of such standards and are not one.

## Scope

| Text | Rules |
|---|---|
| Documentation, READMEs, runbooks, release notes | This skill. |
| Error messages, help text, log lines a person acts on | This skill. |
| Commit messages | The `/commit` skill and the commit lint. |
| Code comments | The project's rule for comments. |
| Instructions for an agent | No rule. Write them as clearly as you can. |

These sets of rules differ on purpose. A commit body may use a
semicolon and this skill forbids one. Do not carry a rule across.

Apply the skill to text you write and to a passage whose meaning you
change. Leave other existing prose as it is.

## 1. Classify

Decide what each passage is before you write it. Do not mix the two
kinds in one paragraph.

| Kind | Tells the reader | Form |
|---|---|---|
| Procedure | What to do | Imperative. At most 20 words in a sentence. One instruction in a sentence. Numbered steps in the order they happen. |
| Description | What is true | Simple present or simple past. At most 25 words in a sentence. One topic in a paragraph. At most six sentences in a paragraph. |

## 2. Write

Order:

1. Put the answer first. The first sentence gives the result, the
   decision or the request. The reasons follow.
2. Put the condition first: "If the build fails, run the clean step."
   The reader then knows if the sentence applies before the reader
   acts.
3. Put what the reader knows before what is new.

Sentences:

1. Give one new fact in a sentence.
2. Write short and complete sentences. Keep the articles and keep
   "that". A sentence without them is shorter and harder to read.
3. Use the active voice and name the doer: "The script deletes the
   cache."
4. Use only these modal verbs: `can` for what is possible, `will` for
   what happens, `must` for what is required. A reader takes "should"
   as optional, so do not use it. Do not use "may", "might", "could"
   or "would".
5. Use the simple tenses: "the check fails", "the check failed". Do
   not write "has been", "had been" or "will have".
6. Use a verb for an action: "the tool decides", not "a decision is
   made by the tool".
7. Do not use a verb that ends in `-ing` as the verb of a sentence or
   to join two clauses. Write "the tool reads the file and prints the
   total", not "reading the file, the tool prints the total".
8. Use at most three nouns in a row. Write "the limit of the retry
   count for a build", not "the build retry count limit value".
9. Use one negative in a sentence at most. Say what is: "keep the
   file" is clearer than "do not remove the file", unless the warning
   is the point.
10. Do not use a semicolon, a contraction or text in parentheses.
    Write two sentences.
11. Do not use a verb made of a verb and a small word, where one verb
    does the work: "start", not "fire up". "remove", not "get rid of".
12. Use the literal word. Do not use an idiom or a metaphor.
13. Give the number and its unit: "40 seconds", not "a while".

A warning has three parts in this order: the level of risk, the
command or the condition, and what happens. "Danger: do not open the
cover while the fan turns. The blades cut."

Layout:

1. Use a numbered list for steps and a list of bullets for items of
   one kind. Keep a reason in a sentence: a list cannot hold a
   "because".
2. Use a table when you compare items on the same properties.
3. A heading says what the section contains.
4. Put commands, paths and names in code format, exactly as the
   reader types them.
5. Do not use emoji, exclamation marks or bold for emphasis in a
   sentence.

## 3. One word, one meaning

Choose the term for each thing and each action before you write, and
use only that term. A second word tells the reader that there is a
second thing. These words are often mixed:

| Choose one | From |
|---|---|
| The act of a test | check, verify, confirm, validate |
| The stored values | configuration, settings, options |
| The start of a program | run, execute, launch, invoke |
| What appears on a screen | show, display, print |
| A wrong result and a stopped operation | error, failure, fault. Give each its own meaning or use one. |

Keep the words of the subject. A term that the field uses is not
replaced by a simpler one. Explain it the first time it appears.

Make each "it", "this" and "that" point at one clear noun. If there is
a doubt, repeat the noun.

## 4. Cut the filler

A word that carries no fact is deleted. It is not replaced.

| Delete | Replace |
|---|---|
| basically, simply, just, very, really, actually | |
| please note that, it is worth noting that | |
| in order to | to |
| due to the fact that | because |
| at this point in time | now |
| in the event that | if |
| is able to | can |
| a number of | the number, or "some" |
| make use of, utilize | use |
| prior to, subsequent to | before, after |
| with regard to, in terms of | about |
| it is possible that | name the condition |

State a doubt once, at the place it applies, and say what settles it.

## Exact text

Code, identifiers, commands, paths, quoted messages, names and a
number with its unit stay exactly as they are. Each counts as one
word. Do not correct the grammar of a quoted message.

## 5. Check

Do this check every time, on the finished text. Do not skip it for a
short text.

1. Find the three longest sentences and count their words. Split each
   one that is over its limit.
2. Search for `should`, `may`, `might`, `could` and `would`. Replace
   each or remove it.
3. Search for `has been`, `have been`, `had been`, `;`, `(` and `'`
   in a contraction. Rewrite each.
4. Read each `if` and `when`. It must start its sentence.
5. Search for the words you rejected in step 3. Replace each with
   the chosen term.
6. Read the first sentence of each section. It must give the answer.

Keep the meaning. Do not drop a fact, a number or a caveat to meet a
limit: write a second sentence. If the source is not clear about its
meaning, ask or mark the place. Do not guess a meaning and write it
clearly.
