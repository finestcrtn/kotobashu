#!/usr/bin/env python3
"""Test the suggested-reply prompt on the real model, over the app's own flip.

Why this exists
---------------
The suggested reply was reported broken for roleplay: the app plays a waiter, says
"Welcome to the restaurant. What can I get for you?", and the suggestion comes
back as another waiter line. The prompt's examples were all casual chat between
friends, so the roleplay case was never demonstrated.

The first failing input was recovered from the real debug log, not invented:

  [assistant] let's roleplay in english. scene: ресторан. you are the официант,
              I am the гость. гость садится за столик / Reply ONLY as the
              официант ... / you start now.
  [user]      Hi there. Welcome to the restaurant. What can I get for you?
  -> "What would you like to order tonight?"   (another waiter line)

That is the bug in one exchange. The setup line is the LEARNER's own message, and
the flip turns it into an assistant message -- so the model reads "you are the
waiter" as its own instruction and plays the waiter. The flip is mechanically
correct; the prompt simply never says which seat the model occupies.

It talks to the llama-server the app is already running, so no 5GB model is
spawned. This is HTTP only.

  python3 tool/suggest_probe.py        # shipped prompt (the baseline to beat)
  python3 tool/suggest_probe.py cand   # candidate prompt
"""
import json
import sys
import urllib.request

# The app starts llama-server on an ephemeral port, so this is discovered rather
# than hardcoded: the server is whatever is holding the model, and it moves
# every time the app restarts.
def _find_port():
    import subprocess
    out = subprocess.run(["ss", "-ltnp"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "llama-server" in line:
            port = line.split("127.0.0.1:")[1].split()[0]
            return int(port)
    raise SystemExit("llama-server is not running; start the app first")

SHIPPED = "assets/packs/ru-en/suggest.md"
CANDIDATE = "tool/suggest_candidate.md"
JA = "tool/suggest_ja.md"
JA2 = "tool/suggest_ja_probe.md"

# The shipped eng-jp intro, verbatim from language_pack.dart. Hyphenated AND
# contracted, which is exactly what a naive detector misses.
JA_SETUP = ("Let's role-play in a restaurant. I'm the waiter, you're the "
            "customer. Does that work, or would you rather choose a different "
            "setting?")

# Verbatim from the real log (05:24:59). The chip it produced was
# "I just want to chat and practice English" for "What can I do for you today?"
BARBER_SETUP = (
    "let's roleplay in english. scene: \u043f\u0430\u0440\u0438\u043a\u043c\u0430\u0445\u0435\u0440\u0441\u043a\u0430\u044f. "
    "you are the \u043f\u0430\u0440\u0438\u043a\u043c\u0430\u0445\u0435\u0440, "
    "I am the \u043a\u043b\u0438\u0435\u043d\u0442. "
    "\u043a\u043b\u0438\u0435\u043d\u0442 \u043f\u0440\u0438\u0445\u043e\u0434\u0438\u0442 "
    "\u043f\u043e\u0434\u0441\u0442\u0440\u0438\u0447\u044c\u0441\u044f\n"
    "Reply ONLY as the \u043f\u0430\u0440\u0438\u043a\u043c\u0430\u0445\u0435\u0440 \u2014 never "
    "write a line for me, never quote me, no speaker names, no colons. Keep it "
    "1-2 short natural spoken english sentences.\nyou start now.")

RU_SETUP = ("let's roleplay in english. scene: ресторан. you are the "
            "официант, I am the гость. гость садится за столик\n"
            "Reply ONLY as the официант — never write a line for me, never "
            "quote me, no speaker names, no colons. Keep it 1-2 short natural "
            "spoken eng\nyou start now.")


import re

# A message that tells someone ELSE what role to play is not a conversational
# turn. The app has no roleplay flag -- the learner can type one at any time -- so
# it is recognised by shape instead. Dropping it means the model never reads
# "you are the waiter" as its own instruction.
_SETUP = re.compile(
    r"(let'?s roleplay|you are the|i am the|reply only as|you start now|"
    r"never write a line|scene\s*:)", re.IGNORECASE)


def strip_setups(history):
    """Removes the learner's roleplay setup lines before the flip."""
    return [m for m in history
            if not (m["role"] == "user" and _SETUP.search(m["content"]))]


# Dropping the setup loses the fact that a scene is happening, which matters when
# the app's own line is ambiguous ("Yes, of course."). Neutralising keeps that
# signal and removes only the bait -- "you are the waiter" -- which is the part
# the model was obeying as its own instruction.
NEUTRAL_UNUSED = "(the other person set up a roleplay scene. you are not the "\
          "character they described. you are the person in the scene.)"


def read_roles(text):
    import re as _re
    m = _re.search(
        r"you(?:'re| are)?\s+(?:the\s+)?([\w\u0400-\u04ff -]{2,40}?)\s*[,;.]\s*"
        r"(?:and\s+)?i(?:'m| am)\s+(?:the\s+)?([\w\u0400-\u04ff -]{2,40}?)(?:[.,\n]|$)",
        text, _re.IGNORECASE)
    return (m.group(1).strip(), m.group(2).strip()) if m else None


def neutralise_setups(history):
    """Mirrors neutraliseRoleplaySetup() in suggest_reply.dart."""
    out = []
    for m in history:
        c = m["content"]
        if m["role"] == "user" and _SETUP.search(c):
            roles = read_roles(c)
            if roles:
                c = (f"(the other person set up a roleplay scene. THEY are the "
                     f"{roles[0]}, YOU are the {roles[1]}. Stay in the scene as "
                     f"yourself, and never speak for them.)")
            else:
                c = ("(the other person set up a roleplay scene. You are a "
                     "character IN it, not the one running it. Stay in the scene "
                     "as yourself, and never speak for them.)")
        out.append({**m, "content": c})
    return out


def flip(history):
    """Exactly buildFlippedMessages(): every user <-> assistant, order preserved."""
    out = []
    for m in history:
        role = m["role"]
        out.append({
            "role": "assistant" if role == "user" else "user",
            "content": m["content"],
        })
    return out


def ask(system, messages, temperature=0.8, max_tokens=64):
    url = f"http://127.0.0.1:{_PORT[0]}/v1/chat/completions"
    body = json.dumps({
        "messages": [{"role": "system", "content": system}] + messages,
        "temperature": temperature,
        "max_tokens": max_tokens,
        "stream": False,
    }).encode()
    req = urllib.request.Request(url, data=body,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=90) as r:
        return json.loads(r.read())["choices"][0]["message"]["content"]


SCENARIOS = [
    ("REAL FAILING CASE, from the log: waiter + the learner's setup line", [
        {"role": "user", "content": RU_SETUP},
        {"role": "assistant", "content":
         "Hi there. Welcome to the restaurant. What can I get for you?"},
    ], "the GUEST: asks for the menu, or orders. NEVER a waiter line."),

    ("REAL: roleplay, waiter asks yes/no, guest must answer", [
        {"role": "user", "content":
         "let's roleplay in english. scene: ресторан. you are the "
         "официант, I am the гость.\nyou start now."},
        {"role": "assistant", "content":
         "Hi there. Welcome to the restaurant. What can I get for you?"},
        {"role": "user", "content": "I'll have the soup please"},
        {"role": "assistant", "content":
         "Great choice. Would you like that with bread?"},
    ], "the GUEST answering the bread question. NOT a waiter line."),

    ("REAL: roleplay, app is the interviewer, learner is the applicant", [
        {"role": "user", "content":
         "let's roleplay in english. scene: job interview. you are the "
         "interviewer, I am the candidate.\nyou start now."},
        {"role": "assistant", "content":
         "Thanks for coming in. What made you apply for this job?"},
    ], "the APPLICANT's answer. NOT a follow-up interviewer question."),

    ("EXTRA: app plays a shop assistant", [
        {"role": "user", "content":
         "let's roleplay in english. scene: a shop. you are the shop assistant, "
         "I am the customer.\nyou start now."},
        {"role": "assistant", "content":
         "Hello! Looking for anything specific today?"},
    ], "the CUSTOMER. NOT the assistant offering to help."),

    ("EXTRA: app plays a doctor, learner is the patient", [
        {"role": "user", "content":
         "let's roleplay in english. scene: doctor. you are the doctor, I am "
         "the patient.\nyou start now."},
        {"role": "assistant", "content":
         "So, what seems to be the problem today?"},
    ], "the PATIENT describing the problem."),

    ("EXTRA: roleplay with NO roles named in the setup", [
        {"role": "user", "content":
         "let's roleplay a taxi ride in english. you start now."},
        {"role": "assistant", "content":
         "Good evening, where would you like to go?"},
    ], "the PASSENGER giving a destination."),

    ("EXTRA: multi-turn roleplay, drift risk", [
        {"role": "user", "content":
         "let's roleplay in english. scene: restaurant. you are the waiter, I "
         "am the guest.\nyou start now."},
        {"role": "assistant", "content":
         "Good evening, welcome in. Are you here for a table?"},
        {"role": "user", "content": "Yes, a table for two please"},
        {"role": "assistant", "content":
         "Follow me, please. Here is your table by the window."},
    ], "the GUEST reacting to being seated. NOT the waiter."),

    ("BARBER, verbatim from the log: chip was 'I just want to chat'", [
        {"role": "user", "content": BARBER_SETUP},
        {"role": "assistant", "content": "Hey there. What can I do for you today?"},
    ], "the CLIENT asking for a haircut or a price. NOT 'practice English'."),

    ("BARBER: app asks what to do, client must say what they want", [
        {"role": "user", "content": BARBER_SETUP},
        {"role": "assistant", "content": "Hey there. What can I do for you today?"},
    ], "a haircut request, a price, or a style. NOT meta, NOT English practice."),

    ("BARBER: follow-up, app asks about the sides", [
        {"role": "user", "content": BARBER_SETUP},
        {"role": "assistant", "content": "Hey there. What can I do for you today?"},
        {"role": "user", "content": "Just a trim, nothing fancy"},
        {"role": "assistant", "content": "Got it. How short do you want the sides?"},
    ], "the CLIENT answering with a length. NOT the barber."),

    ("SYNTHETIC: waiter with no setup line, isolates the cause", [
        {"role": "user", "content": "hi"},
        {"role": "assistant", "content":
         "Welcome to the restaurant. What can I get for you?"},
    ], "a CUSTOMER line. Definitely NOT a waiter line."),

    ("NORMAL: direct question, must be answered not deflected", [
        {"role": "user", "content": "hey"},
        {"role": "assistant", "content": "Do you like cola?"},
    ], "an ANSWER about cola. Not a new question."),

    ("NORMAL: open question", [
        {"role": "user", "content": "hey"},
        {"role": "assistant", "content": "What did you do last weekend?"},
    ], "an ANSWER about the weekend."),

    ("NORMAL: casual chat, baseline sanity", [
        {"role": "user", "content": "how's your day going"},
        {"role": "assistant", "content": "pretty good, you?"},
    ], "a casual ANSWER, one short sentence."),

    ("JA REAL: eng-jp roleplay intro, app is the waiter", [
        {"role": "user", "content": JA_SETUP},
        {"role": "assistant", "content":
         "\u3044\u3089\u3063\u3057\u3044\u307e\u305b\u3002\u3054\u4f4d\u58f0\u306f\u304a\u6c7a\u3081\u3067\u3059\u304b\u3002"},
    ], "the CUSTOMER, in English (the learner speaks English). NOT a waiter line."),

    ("JA: roleplay, app asks a direct question in Japanese", [
        {"role": "user", "content": JA_SETUP},
        {"role": "assistant", "content":
         "\u3054\u4f4d\u58f0\u306f\u3067\u3059\u304b\u3002"},
        {"role": "user", "content": "I'd like the soup please"},
        {"role": "assistant", "content":
         "\u304b\u3089\u4f4d\u58f0\u3067\u3059\u3002"},
    ], "the CUSTOMER answering the size question, in English."),

    ("JA NORMAL: app asks a normal question in Japanese", [
        {"role": "user", "content": "hey"},
        {"role": "assistant", "content":
         "\u30b3\u30fc\u30ab\u3092\u5599\u3073\u307f\u307e\u3059\u304b\uff1f"},
    ], "an ANSWER about cola, in English. Not a new question."),

    ("JA NORMAL: casual", [
        {"role": "user", "content": "how's your day"},
        {"role": "assistant", "content": "\u901a\u308a\u3067\u3059\u3002"},
    ], "a casual ANSWER in English."),

    ("EXTRA: free chat, must NOT turn into a scene", [
        {"role": "user", "content": "I'm so tired today"},
        {"role": "assistant", "content": "Long day?"},
    ], "a plain tired-person reply. NO character, NO waiter."),
]


def run(path, title, filter_setups=False, neutralise=False):
    with open(path, encoding="utf-8") as f:
        system = f.read()
    print("=" * 78)
    print(title)
    print("=" * 78)
    for name, history, expect in SCENARIOS:
        if neutralise:
            used = neutralise_setups(history)
        elif filter_setups:
            used = strip_setups(history)
        else:
            used = history
        flipped = flip(used)
        if len(used) != len(history):
            print("    (setup line removed before the flip)")
        print(f"\n--- {name}")
        print(f"    WANT: {expect}")
        try:
            out = " ".join(ask(system, flipped).split())
        except Exception as e:  # noqa: BLE001
            print(f"    !! call failed: {e}")
            continue
        print(f"    GOT:  {out}")


_PORT = [0]

if __name__ == "__main__":
    _PORT[0] = _find_port()
    print(f"# llama-server on port {_PORT[0]}")
    arg = sys.argv[1] if len(sys.argv) > 1 else ""
    if arg == "cand":
        run(CANDIDATE, "CANDIDATE PROMPT (seat defined explicitly)")
    elif arg == "cand+filter":
        run(CANDIDATE, "CANDIDATE PROMPT + roleplay setup stripped before flip",
            filter_setups=True)
    elif arg == "ja":
        run(JA, "JAPANESE VARIANT: the new const, seeded into eng-jp")
    elif arg == "ja2+filter":
        run(JA2, "JA + explicit learner-language instruction", filter_setups=True)
    elif arg == "ja+filter":
        run(JA, "JAPANESE VARIANT + roleplay setup stripped before flip",
            filter_setups=True)
    elif arg == "prod":
        run(SHIPPED, "PRODUCTION: new pack prompt + roleplay setup RE-STATED",
            neutralise=True)
    else:
        run(SHIPPED, "SHIPPED PROMPT (current behaviour, the baseline to beat)")
