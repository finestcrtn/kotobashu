#!/usr/bin/env python3
"""Compare the Russian in LLM-A's replies, old master prompt vs new.

Why this exists
---------------
The Russian in the app was reported as broken. Pulled from the real log, the
failures are all the same disease -- the English sentence translated word for word
into Russian, and in a few cases outright ungrammatical:

  "Что ты имеешь в виду?"          literal copy of "what do you mean"
  "Работа иногда скучная."         textbook, no spoken particles
  "Я работаю в технари."          wrong case (needs "в айтишке" / "в технарях")
  "Иногда это довольно безумие."    a noun where an adverb is needed
  "Я занята работой."              stiff, wrong preposition

The shipped master prompt had rules about WHEN to use Russian and nothing at all
about the quality of it, so nothing pushed back on any of that.

The exchanges below are the ones that produced those lines, plus their
neighbours, so the same kind of sentence is asked for again rather than an easy
unrelated one. Each reply is read and judged by hand -- there is no automatic
Russian score here, because that is the thing that was already wrong.

It talks to the llama-server the app is already running. HTTP only.

  python3 tool/russian_probe.py old   # shipped master prompt
  python3 tool/russian_probe.py new   # with the Russian quality section
"""
import json
import subprocess
import sys
import urllib.request

SHIPPED = "tool/master_baseline.md"
CANDIDATE = "tool/master_candidate.md"


def find_port():
    out = subprocess.run(["ss", "-ltnp"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "llama-server" in line:
            return int(line.split("127.0.0.1:")[1].split()[0])
    raise SystemExit("llama-server is not running; start the app first")


PORT = find_port()
URL = f"http://127.0.0.1:{PORT}/v1/chat/completions"

# The level line the master prompt carries a {level} placeholder for.
LEVEL = "The friend is working on everyday conversation."

TURNS = [
    ("Okay, my commute is such a pain lately.",
     "'such a pain' was in the prompt's own list and came out as 'вот боль'"),
    ("That meeting today was kinda wild honestly.",
     "'wild' was listed as 'безумие', a NOUN -- produced 'довольно безумие'"),
    ("My coworker keeps saying oof every time something breaks.",
     "small interjection: does a real one come out"),
    ("Ugh, I'm so tired I can barely think.",
     "plain reaction; is any Russian natural at all"),
    ("Sorry, I didn't catch that.",
     "the 'clearly lost' path, which is when Russian is allowed"),
    ("Я не понял, что значит undercut.",
     "friend is lost in Russian -- the main place Russian is allowed"),
]


# A single user turn makes the app answer in English only, because its own rule
# says "if the friend said something in English you MUST reply in English only".
# In the real app Russian appears from the THIRD turn on, once the pattern is
# established in the history. This prefix reproduces that, using the actual
# opening of the logged conversation.
HISTORY = [
    {"role": "user", "content": "Hey, how's your week going?"},
    {"role": "assistant", "content":
     "Busy, honestly. Немного устала, но привыкла."},
    {"role": "user", "content": "Yeah, work has been boring sometimes."},
    {"role": "assistant", "content":
     "Знаю, чувствую. Иногда прям хочется выходных."},
]


def ask(system, user, temperature=0.7, max_tokens=120):
    body = json.dumps({
        "messages": [
            {"role": "system", "content": system.replace("{level}", LEVEL)},
            *HISTORY,
            {"role": "user", "content": user},
        ],
        "temperature": temperature,
        "max_tokens": max_tokens,
        "stream": False,
    }).encode()
    req = urllib.request.Request(URL, data=body,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.loads(r.read())["choices"][0]["message"]["content"]


# The failures in the real log all came from a WORK/roleplay context, where the
# app is speaking a character and bends its own language rules. Free chat barely
# produces Russian at all under either prompt, so it cannot show a difference.
RP = [
    "I work in tech, like coding stuff. Я работаю в айтишке.",
    "My manager is always pushing us. Он вечно требует больше.",
    "Do you like working with people?",
    "Я иногда думаю уволиться.",
    "That sounds like a lot of stress. Бесит, когда всё горит.",
]


def run_rp(path, title):
    with open(path, encoding="utf-8") as f:
        system = f.read()
    print("=" * 78)
    print(title + "  --  WORK ROLEPLAY, where the failures actually happened")
    print("=" * 78)
    for user in RP:
        print(f"\n--- FRIEND: {user}")
        try:
            out = " ".join(ask(system, user).split())
        except Exception as e:  # noqa: BLE001
            print(f"    !! call failed: {e}")
            continue
        print(f"    LLM-A:  {out}")


def run(path, title):
    with open(path, encoding="utf-8") as f:
        system = f.read()
    print("=" * 78)
    print(title)
    print("=" * 78)
    for user, note in TURNS:
        print(f"\n--- FRIEND: {user}")
        print(f"    (watching: {note})")
        try:
            out = " ".join(ask(system, user).split())
        except Exception as e:  # noqa: BLE001
            print(f"    !! call failed: {e}")
            continue
        print(f"    LLM-A:  {out}")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "new":
        run_rp(CANDIDATE, "NEW master prompt")
        run(CANDIDATE, "NEW master prompt (free chat)")
    else:
        run_rp(SHIPPED, "SHIPPED master prompt")
        run(SHIPPED, "SHIPPED master prompt (free chat)")
