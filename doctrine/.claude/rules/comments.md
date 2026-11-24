---
paths:
  - "**/*.nix"
  - "**/*.sh"
  - "**/*.py"
---

# Comments

A comment states a reason the code cannot state: an invariant, a fact
about the hardware or the protocol, a limit and what sets it, or a
constraint the next edit must keep. A comment that does none of these
is deleted.

1. **What, then why.** A doc comment on a function, a type or a
   module says in one sentence what the item does, then why it
   exists. It does not say what the item is not or does not do.
2. **One owner.** A reason is written once, at the item it belongs
   to: a reason for a whole module in the module's doc, a reason for
   one item on that item. Every other place points to the owner by
   name and does not write the reason again, not in another module
   and not in a test. A reason written twice drifts apart at the
   next edit.
3. **The conclusion, not the search.** State the fact that holds now
   and the one reason it holds. Leave out what was tried, the earlier
   value, what broke, the measurements, dates and issue numbers. A
   history that still helps a reader goes into the project's
   documentation. Most histories do not.
4. **No alternatives and no plans.** Do not list a design that was
   rejected or work that is still to do. Work that is put off is an
   issue, not a comment.
5. **No restatement.** Delete a doc that says the item's name in
   words, a field doc that repeats the field, and a comment above a
   line that reads the same without it. Do not list the items, the
   callers or the steps that the code below already shows. A test
   function has no doc comment: a reason inside a test is a plain
   comment at the line it explains.
6. **Two sentences.** A reason that needs more is rewritten as the
   limit it protects and the fact behind that limit, and the rest is
   cut. A module doc that needs more holds text that belongs in the
   documentation.

Write full sentences. Do not put an aside in parentheses. Do not
claim a size or an effort, as "small" and "simply" do. Describe what
the code does, not where it came from.

Apply the rule to a comment you write and to a comment whose code you
change. Check a claim against the code before you keep it: a comment
that the code no longer supports is corrected or deleted, not
shortened. Leave the other comments of the file as they are, unless
the task is to clean them.

A doc comment that a tool turns into output, such as a help text or a
schema description, follows the rules for that output.
