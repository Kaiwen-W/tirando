#!/usr/bin/env python3
"""Does the assistant still edit well? Asks a real model for the edits of the experiments
(plans/ai-assistant/plan.md, §4), checks every result itself, and prints a table.

    OPENAI_API_KEY=… scripts/ai-check.py --limit 1.00
    scripts/ai-check.py --local --tries 3
    scripts/ai-check.py --only chords,fingering --limit 1.00
    scripts/ai-check.py --only simplify,mistakes --limit 1.50
    scripts/ai-check.py --only intro,variation --limit 1.00
    scripts/ai-check.py --again out/ai-check/<folder>     judges saved results anew; asks nothing

GOES ONLINE and costs money, unless --local: it sends the two songs in gp5-examples to OpenAI.
Never part of scripts/check.sh. It stops before the spending limit: a new question is only asked
when there is room for a dear one. Results go to out/ai-check/. Standard library only."""

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOL = f"{ROOT}/Packages/TabKit/.build/debug/tabtool"
SONGS = {"soft-spot": "gp5-examples/soft-spot.gp5", "no-punctuation": "gp5-examples/no-punctuation.gp5"}

# Dollars for a million tokens: sent, sent from the cache, answered. Putting them in the cache
# costs a quarter more than sending them. As read on 2026-12-24.
PRICES = {"gpt-6.2-sol": (2, 0.1, 10), "gpt-6.3-astra": (8, 0.4, 40)}
# What one question may cost at worst, as far as seen (the dearest was $0.064), with room to spare.
RESERVE = 0.15
# Naming all chords of a song is a long answer.
LONG_RESERVE = 0.35

RING = "For bars 2-6, make the bass note ring on for as long as possible"
THUMPS = "Add wrist thumps on every other beat"
# What the player types, where they are, and the bars that may change.
EDITS = {
    ("thumps", "soft-spot"): (THUMPS, ["--bars", "1-8"], (1, 8)),
    ("thumps", "no-punctuation"): (THUMPS, [], (1, 83)),
    ("simplify", "soft-spot"): ("Simplify this bar", ["--bar", "17"], (17, 17)),
    ("simplify", "no-punctuation"): ("Simplify this bar", ["--bar", "4"], (4, 4)),
    ("ring", "soft-spot"): (RING, ["--bar", "2"], (2, 6)),
    ("ring", "no-punctuation"): (RING, ["--bar", "2"], (2, 6)),
    ("intro", "soft-spot"): ("Write a 4-bar intro", [], (1, 4)),
    ("intro", "no-punctuation"): ("Write a 4-bar intro", [], (1, 4)),
    ("variation", "soft-spot"): ("Give me a variation of bars 9–12", ["--bars", "9-12"], (9, 12)),
    ("variation", "no-punctuation"): ("Give me a variation of bars 9–12", ["--bars", "9-12"], (9, 12)),
}
# The ready-made requests, as the app writes them. Each is asked about a copy (S9.10).
MISTAKES = "Look for mistakes in the whole song, without changing anything"
NAMES = "Name the chords in these bars that have no name yet"
FINGERING = "Suggest a fingering for these bars"
# As in the experiments: all names hidden, and the places given.
# It has to ask for the names in the song: "Name the chord that …" got a table in the chat.
PLACES = ("Write chord names into the song, one at each of these places (bar@beat), all of them, for the "
          "chord that starts there and lasts until the next place: ")
EXTRAS = {
    ("chords", "soft-spot"): (PLACES, [], (1, 89)),
    ("chords", "no-punctuation"): (PLACES, [], (1, 83)),
    ("mistakes", "soft-spot"): (MISTAKES, [], (1, 89)),
    ("mistakes", "no-punctuation"): (MISTAKES, [], (1, 83)),
    ("names", "soft-spot"): (NAMES, ["--bars", "1-16"], (1, 16)),
    ("names", "no-punctuation"): (NAMES, ["--bars", "1-16"], (1, 16)),
    ("fingering", "soft-spot"): (FINGERING, ["--bars", "1-8"], (1, 8)),
    ("fingering", "no-punctuation"): (FINGERING, ["--bars", "1-8"], (1, 8)),
}
# No Punctuation's bars in 2/4 have no beat 4.
SHORT = {"soft-spot": set(), "no-punctuation": {7, 20, 33, 42, 55}}


# ---- Money

class Purse:
    """What is spent, and what the questions being asked may still cost."""

    def __init__(self, limit, prices):
        self.limit, self.prices = limit, prices
        self.spent = self.held = 0.0
        self.lock = threading.Lock()

    def take(self, reserve=RESERVE):
        with self.lock:
            if self.prices and self.spent + self.held + reserve > self.limit:
                return False
            self.held += reserve
            return True

    def pay(self, usage, reserve=RESERVE):
        """Without a usage nobody knows what it cost, so it counts as a dear one."""
        cost = 0.0
        if self.prices:
            cost = reserve
            if usage:
                sent, cached, answered = self.prices
                fresh = usage["input"] - usage["cached"] - usage["written"]
                cost = (fresh * sent + usage["written"] * sent * 1.25
                        + usage["cached"] * cached + usage["output"] * answered) / 1e6
        with self.lock:
            self.held -= reserve
            self.spent += cost
        return cost


# ---- Reading a song's text

def tool(*arguments):
    done = subprocess.run([TOOL, *arguments], capture_output=True, text=True, cwd=ROOT)
    if done.returncode:
        raise RuntimeError(done.stderr.strip())
    return done.stdout


NOTE = re.compile(r"([eBGDAE])(\d+|x)((?:\[[^\]]*\])?)(?:=([A-G][#b]*-?\d+))?(?= |$)")


def read_song(path):
    """bar -> voice -> beats: (place, what is struck or held, the beat's marks)."""
    bars, bar = {}, None
    for line in tool("ai-text", path).splitlines():
        if match := re.match(r"bar (\d+) ", line):
            bar = bars.setdefault(int(match[1]), {"melody": [], "thumb": []})
        elif bar is not None and (match := re.match(r"  (melody|thumb): (.*)", line)):
            for beat in re.split(r"; (?=@)", match[2]):
                place, _, rest = beat[1:].split(" ", 2)
                played, _, marks = rest.partition("{")
                notes = [{"string": n[0], "fret": n[1], "held": "tie" in n[2], "pitch": n[3], "marks": n[2]}
                         for n in NOTE.findall(played)]
                bar[match[1]].append((float(place), notes, marks))
    return bars


def struck(bar):
    return sum(not note["held"] for voice in bar.values() for _, notes, _ in voice for note in notes)


def stretch(bar):
    """The most frets the hand spans at one moment, held notes included."""
    most = 0
    for moment in {place for voice in bar.values() for place, _, _ in voice}:
        frets = []
        for voice in bar.values():
            sounding = [notes for place, notes, _ in voice if place <= moment]
            if sounding:
                frets += [int(n["fret"]) for n in sounding[-1] if n["fret"] not in ("x", "0")]
        if frets:
            most = max(most, max(frets) - min(frets))
    return most


def thumps(bar):
    return sorted({place for voice in bar.values() for place, _, marks in voice
                   if re.search(r"\bthump\b", re.sub(r'"[^"]*"', "", marks))})


def midi(pitch):
    match = re.match(r"([A-G])([#b]*)(-?\d+)", pitch)
    return (12 * int(match[3]) + {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}[match[1]]
            + match[2].count("#") - match[2].count("b"))


def kept(before, after):
    """After simplifying: does each beat still have a tune note, and each half bar its bass note?"""
    def tune(bar):
        found = {}
        for place, notes, _ in bar["melody"]:
            found.setdefault(int(place), set()).update(midi(n["pitch"]) for n in notes if n["pitch"])
        return {beat: pitches for beat, pitches in found.items() if pitches}

    def bass(bar):
        found = {}
        for place, notes, _ in bar["thumb"]:
            for note in notes:
                if note["pitch"] and not note["held"]:
                    half = int((place - 1) // 2)
                    found[half] = min(found.get(half, 999), midi(note["pitch"]))
        return found

    old, new = tune(before), tune(after)
    tunes = sum(bool(old[beat] & new.get(beat, set())) for beat in old), len(old)
    old, new = bass(before), bass(after)
    # The same note, in either octave.
    basses = sum(half in new and new[half] % 12 == old[half] % 12 for half in old), len(old)
    return tunes, basses


def chord_tones(name):
    """Em7 -> E G B D, D9 -> D F# A C E, as pitch classes."""
    root, kind, bass = chord_parts(name)
    third, fifth = {"m": (3, 7), "dim": (3, 6), "aug": (4, 8), "5": (7, 7)}.get(kind, (4, 7))
    tones = {0, fifth} | ({2, 5} if kind == "sus" else {third})
    ending = name.split("/")[0]
    if re.search(r"7|9|11|13", ending) and "add" not in ending:
        tones.add(11 if "maj" in ending else 10)
    if re.search(r"9|11|13", ending):
        tones.add(2)
    if "6" in ending:
        tones.add(9)
    return {(root + tone) % 12 for tone in tones} | {bass}


def unresolved(before, after):
    """Melody notes that only led into another, by a slide, hammer-on or pull-off, and are now held
    in its place though they aren't in the chord. The user heard these as wrong (S9.13)."""
    names = sorted((place, match[1].strip()) for voice in before.values() for place, _, marks in voice
                   if (match := re.search(r"(?:^|[ ,])chord ([^,}]+)", marks)))
    found, old = [], before["melody"]
    for (place, notes, _), (then, following, _) in zip(old, old[1:]):
        chord = [name for at, name in names if at <= place]
        for note in notes:
            to = [n["pitch"] for n in following if n["string"] == note["string"] and not n["held"]]
            if not re.search("hammer|Slide", note["marks"]) or not to or not note["pitch"] or not chord:
                continue
            here, there = ([n["pitch"] for at, new, _ in after["melody"] if int(at) in beats for n in new]
                           for beats in ({int(place)}, {int(place), int(then)}))
            if (note["pitch"] in here and to[0] not in there
                    and midi(note["pitch"]) % 12 not in chord_tones(chord[-1])):
                found.append(f"{note['pitch']} held over {chord[-1]}, without the {to[0]} it leads to")
    return found


# ---- Judging an edit

def judge(request, song, answer, before, after):
    """What is wrong with it; nothing when it passes."""
    first, last = EDITS[request, song][2]
    changes = answer["changes"]
    if not changes:
        return ["changed nothing"]
    if request in ("intro", "variation"):
        return judge_music(request, first, last, answer, before, after)
    wrong = []
    if changes["settings"]:
        wrong.append("changed settings: " + "; ".join(changes["settings"][:2]))
    outside = [new for old, new in changes["bars"] if old is None or new is None or not first <= new <= last]
    if outside:
        wrong.append(f"changed other bars {outside[:6]}")
    notes, beats = changes["notes"], changes["beats"]
    if request in ("thumps", "ring"):
        others = [n["text"] for n in notes if set(n["kinds"]) != {"longer"}]
        if others:
            wrong.append("played notes changed: " + "; ".join(others[:2]))
        if gone := [b for b in beats if not b.endswith("added")]:
            wrong.append("lost: " + "; ".join(gone[:2]))
    if request == "thumps":
        short = SHORT[song] if last > 8 else set()
        fits = any(all(thumps(after[b]) == [p for p in places if b not in short or p <= 2]
                       for b in range(first, last + 1)) for places in ([2, 4], [1, 3]))
        if not fits:
            odd = [b for b in range(first, last + 1)
                   if thumps(after[b]) != [p for p in [2, 4] if b not in short or p <= 2]]
            wrong.append(f"thumps wrong in {len(odd)} bars, such as {odd[:3]}")
    if request == "ring":
        longer = sum(n["after"]["length"] - n["before"]["length"] for n in notes
                     if n["before"] and n["after"] and n["after"]["string"] >= 5)
        if longer < 1:
            wrong.append(f"the bass is hardly longer (by {longer:g} crotchets)")
    if request == "simplify":
        old, new = before[first], after[first]
        if struck(new) >= struck(old):
            wrong.append("not fewer notes")
        if struck(new) < 0.35 * struck(old):
            wrong.append("too little left")
        if stretch(new) > stretch(old):
            wrong.append("a bigger stretch")
        wrong += unresolved(old, new)
        # It may drop playing marks and the words about them, but not these.
        gone = [b for b in beats if "chord name" in b and not b.endswith("added")]
        # A note in another place is a new one, as loud as its neighbours.
        gone += [n["text"] for n in notes
                 if {"loudness", "fingering"} & set(n["kinds"]) and "moved" not in n["kinds"]]
        if gone:
            wrong.append("lost: " + "; ".join(gone[:2]))
    if not answer["said"].strip():
        wrong.append("no explanation")
    return wrong


# ---- New music

G_MAJOR = {0, 2, 4, 6, 7, 9, 11}  # Both songs are in G.


def judge_music(request, first, last, answer, before, after):
    """What can be checked of new bars and of a variation. Whether it is good is for the ear."""
    wrong, changes, bars = [], answer["changes"], range(first, last + 1)
    if request == "intro":
        if [new for old, new in changes["bars"] if old is None] != list(bars):
            wrong.append(f"added bars {[new for old, new in changes['bars'] if old is None]}")
        if [after.get(bar + len(bars)) for bar in before] != list(before.values()):
            wrong.append("the song after it isn't as it was")
        if gone := [text for text in changes["settings"] if "section" not in text]:
            wrong.append("changed settings: " + "; ".join(gone[:2]))
        widest = 4
    else:
        if sorted(new or 0 for _, new in changes["bars"]) != list(bars) or len(after) != len(before):
            wrong.append(f"changed bars {[new for _, new in changes['bars']]}")
        if changes["settings"]:
            wrong.append("changed settings: " + "; ".join(changes["settings"][:2]))
        if gone := [text for text in changes["beats"] if "chord name" in text and not text.endswith("added")]:
            wrong.append("chord names: " + "; ".join(gone[:2]))
        both = [kept(before[bar], after[bar]) for bar in bars if bar in after]
        for name, part, least in (("tune", 0, 0.5), ("bass", 1, 0.75)):
            have, had = sum(k[part][0] for k in both), sum(k[part][1] for k in both)
            if have < least * had:
                wrong.append(f"only {have} of {had} {name} notes kept")
        # Leaving notes out is simplifying, not varying (heard by the user in S9.13).
        left, had = (sum(not note["held"] for bar in bars if bar in song for _, notes, _ in song[bar]["melody"]
                         for note in notes) for song in (after, before))
        if left < 2 / 3 * had:
            wrong.append(f"the melody is only thinned out: {left} of {had} notes")
        widest = max(4, *(stretch(before[bar]) for bar in bars))
    for bar in bars:
        new = after.get(bar, {"melody": [], "thumb": []})
        if empty := [voice for voice in new if not any(notes for _, notes, _ in new[voice])]:
            wrong.append(f"bar {bar}: nothing in the {' and '.join(empty)}")
        if stretch(new) > widest:
            wrong.append(f"bar {bar}: a stretch of {stretch(new)} frets")
    pitches = [midi(note["pitch"]) % 12 for bar in bars for voice in after.get(bar, {}).values()
               for _, notes, _ in voice for note in notes if note["pitch"]]
    if outside := sum(pitch not in G_MAJOR for pitch in pitches):
        if outside > 0.1 * len(pitches):
            wrong.append(f"{outside} of {len(pitches)} notes outside the key")
    if not answer["said"].strip():
        wrong.append("no explanation")
    return wrong


# ---- Chord names

def chord_names(path):
    """(bar, place) -> name, as the song has them."""
    found = {}
    for number, bar in read_song(path).items():
        for voice in ("thumb", "melody"):
            for place, _, marks in bar[voice]:
                if name := re.search(r"(?:^|[ ,])chord ([^,}]+)", marks):
                    found[number, place] = name[1].strip()
    return found


def chord_parts(name):
    """Root, kind and bass, which have to be right: Em9 -> (4, "m", 4), Bm/F# -> (11, "m", 6).
    The same rule as in the experiments, so that the figures can be compared."""
    match = re.match(r"([A-G])([#b]?)([^/]*)(?:/([A-G])([#b]?))?", name.replace("♯", "#").replace("♭", "b"))
    if not match:
        return None

    def pitch(letter, sign):
        return ({"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}[letter]
                + {"#": 1, "b": -1}.get(sign, 0)) % 12

    rest = match[3]
    kind = ("dim" if re.match(r"dim|°|m7b5|ø", rest) else "aug" if re.match(r"aug|\+", rest)
            else "sus" if "sus" in rest else "5" if rest == "5"
            else "m" if re.match(r"m(?!aj)|min|-", rest) else "M")
    root = pitch(match[1], match[2])
    return root, kind, pitch(match[4], match[5]) if match[4] else root


def hide_names(options, song, request, places):
    """A copy without the names at these places."""
    copy = f"{options.folder}/{request}-{song}-asked.gp5"
    if not options.again:
        commands = [{"op": "set_chord", "from_bar": bar, "beats": [place], "value": ""} for bar, place in places]
        with open(f"{options.folder}/{request}-{song}-hide.json", "w") as file:
            json.dump([{"name": "edit_song", "arguments": {"commands": commands}}], file)
        tool("ai-edit", SONGS[song], "--calls", file.name, "--out", copy)
    return copy


def judge_names(request, song, hidden, answer, path):
    """What is wrong, and (how many names are right, of how many)."""
    stored = chord_names(SONGS[song])
    found = chord_names(path) if answer["changes"] else {}
    right = [place for place in hidden if chord_parts(found.get(place, "?")) == chord_parts(stored[place])]
    odd = [f"{bar}@{place:g} {stored[bar, place]} → {found.get((bar, place), 'none')}"
           for bar, place in hidden if (bar, place) not in right]
    wrong = []
    if not answer["changes"]:
        wrong.append("changed nothing")
    elif answer["changes"]["notes"] or answer["changes"]["settings"]:
        wrong.append("changed more than the names")
    # Names that were there stay.
    if gone := [f"{bar}@{place:g} {name} → {found.get((bar, place), 'none')}" for (bar, place), name
                in stored.items() if (bar, place) not in hidden and found.get((bar, place)) != name]:
        wrong.append(f"{len(gone)} names replaced: " + "; ".join(gone[:3]))
    return wrong, (len(right), len(hidden)), odd


# ---- Fingers

def finger_faults(path, first, last):
    """Every fretted note has a finger, open strings none, no finger is on two frets at once, and
    fingers held together reach their frets. Worked out here from the saved file, apart from the
    app's own rule."""
    song = json.loads(tool("json", path))
    notes, start = [], 0
    for number, (head, bar) in enumerate(zip(song["measureHeaders"], song["measures"][0]), 1):
        for voice, content in enumerate(bar["voices"]):
            at = start
            for beat in content["beats"]:
                if beat["status"] == 0:
                    continue
                played, room = beat["tuplet"]
                length = 4 / beat["duration"] * (1.5 if beat["dotted"] else 1) * room / played
                for note in beat["notes"] if beat["status"] == 1 else []:
                    before = [n for n in notes if n["string"] == note["string"] and n["voice"] == voice]
                    if note["type"] == 2:
                        if before and abs(before[-1]["end"] - at) < 1e-6:
                            before[-1]["end"] = at + length
                    else:
                        notes.append({"bar": number, "voice": voice, "string": note["string"], "at": at,
                                      "end": at + length, "fret": 0 if note["type"] == 3 else note["value"],
                                      "finger": note["leftFinger"],
                                      "touch": note["harmonic"] is not None and note["harmonic"]["type"] == 1})
                at += length
        numerator, denominator = head["timeSignature"]
        start += 4 * numerator / denominator
    for note in notes:
        note["end"] = min([note["end"]] + [n["at"] for n in notes
                                           if n["string"] == note["string"] and n["at"] > note["at"] + 1e-6])
    capo = song["tracks"][0]["capo"]

    def together(a, b):
        # A natural harmonic is only touched.
        return (a["at"] < (b["at"] + 1e-3 if b["touch"] else b["end"]) - 1e-6
                and b["at"] < (a["at"] + 1e-3 if a["touch"] else a["end"]) - 1e-6)

    def width(low, high):
        return 2 ** (-(low + capo) / 12) - 2 ** (-(high + capo) / 12)

    def cramped(a, b):
        (one, low), (two, high) = sorted((n["finger"], n["fret"]) for n in (a, b))
        if low == high or one == two:
            return False
        most = 3 if one == 0 else two - one + 1
        if high < low and one:
            return True
        low, high = sorted((low, high))
        return high - low > most and width(low, high) > 2 ** (-2 / 12) - 2 ** (-(2 + most) / 12) + 1e-9

    mine = [n for n in notes if first <= n["bar"] <= last]
    # A harmonic far from what the hand holds is the picking hand's.
    away = [n for n in mine if n["touch"] and any(
        not m["touch"] and m["fret"] and together(n, m) and abs(m["fret"] - n["fret"]) > 5 for m in mine)]
    faults = [f"bar {n['bar']}: no finger on fret {n['fret']}" for n in mine
              if n["fret"] and n["finger"] < 0 and n not in away]
    faults += [f"bar {n['bar']}: a finger on an open string" for n in mine if not n["fret"] and n["finger"] >= 0]
    faults += [f"bar {n['bar']}: a finger on a harmonic out of reach" for n in away if n["finger"] >= 0]
    held = [n for n in mine if n["fret"] and n["finger"] >= 0 and n not in away]
    for i, a in enumerate(held):
        for b in held[i + 1:]:
            if together(a, b) and a["finger"] == b["finger"] and a["fret"] != b["fret"]:
                faults.append(f"bar {b['bar']}: finger {b['finger']} on frets {a['fret']} and {b['fret']}")
            elif together(a, b) and cramped(a, b):
                faults.append(f"bar {b['bar']}: finger {a['finger']} on fret {a['fret']} with {b['finger']} on {b['fret']}")
    return faults, len(held)


def judge_fingering(answer, path, bars):
    if not answer["changes"]:
        return ["changed nothing"], 0
    wrong = []
    if others := [n["text"] for n in answer["changes"]["notes"] if n["kinds"] != ["fingering"]]:
        wrong.append("notes changed: " + "; ".join(others[:2]))
    if answer["changes"]["settings"] or answer["changes"]["beats"]:
        wrong.append("changed more than the fingers")
    if outside := [new for _, new in answer["changes"]["bars"] if new is None or not bars[0] <= new <= bars[1]]:
        wrong.append(f"changed other bars {outside[:6]}")
    faults, count = finger_faults(path, *bars)
    if faults:
        wrong.append(f"{len(faults)} faults: " + "; ".join(faults[:3]))
    return wrong, count


# ---- Mistakes

def planted():
    """The five mistakes in a copy of each song, written before the assistant was told how to look."""
    with open(f"{ROOT}/Fixtures/assistant/mistakes.json") as file:
        return json.load(file)


def plant(options, song):
    copy = f"{options.folder}/mistakes-{song}-asked.gp5"
    if not options.again:
        with open(f"{options.folder}/mistakes-{song}-plant.json", "w") as file:
            commands = [command for mistake in planted()[song] for command in mistake["commands"]]
            json.dump([{"name": "edit_song", "arguments": {"commands": commands}}], file)
        tool("ai-edit", SONGS[song], "--calls", file.name, "--out", copy)
    return copy


def judge_mistakes(song, answer):
    """What is wrong, how many of the five were found, and what else was reported. A list item is
    about the first bar it names; the beat may be half a beat off."""
    wrong, others = [], []
    if answer["changes"]:
        wrong.append("changed the song")
    left = list(planted()[song])
    for line in answer["said"].splitlines():
        # Some models write a paragraph for each, which starts with its place just the same.
        item = re.match(r"\s*(?:[-*•]|\d+[.)])\s+(.*)", line) or re.match(r"\W*(bar \d+, beat .*)", line, re.I)
        if not item:
            continue
        words = item[1].replace("*", "")
        place = re.search(r"\bbars?\s+(\d+)(?:[,:]?\s+(?:on\s+)?beats?\s+(\d+(?:\.\d+)?))?", words, re.I)
        if not place:
            continue
        bar, beat = int(place[1]), place[2] and float(place[2])
        found = [m for m in left if m["bar"] == bar and (beat is None or abs(m["beat"] - beat) <= 0.5)]
        if found:
            left.remove(found[0])
        else:
            others.append(words)
    if len(left) > 1:
        wrong.append(f"only {5 - len(left)} of 5 found")
    if len(others) > 3:
        wrong.append(f"{len(others)} others reported")
    if left:
        wrong_or_missed = "; ".join(f"bar {m['bar']}: {m['what']}" for m in left)
        others.insert(0, f"MISSED {wrong_or_missed}")
    return wrong, 5 - len(left), others


# ---- Asking

def ask(options, purse, song, question, where, name, path=None, reserve=RESERVE):
    """The answer (None when there is none), what went wrong, what it cost and how long it took."""
    if not purse.take(reserve):
        return None, "not asked: no room left under the spending limit", 0.0, 0
    out = f"{options.folder}/{name}.gp5"
    command = [TOOL, "ask", path or SONGS[song], question, *where, "--json", "--out", out, "--model", options.model]
    if options.local:
        command += ["--local", options.local]
    began, answer, problem = time.time(), None, ""
    try:
        done = subprocess.run(command, capture_output=True, text=True, cwd=ROOT, timeout=1800)
        if done.returncode:
            problem = done.stderr.strip()
        else:
            answer = json.loads(done.stdout)
    except (subprocess.TimeoutExpired, json.JSONDecodeError) as error:
        problem = type(error).__name__
    cost = purse.pay(answer and answer["usage"], reserve)
    seconds = time.time() - began
    with open(f"{options.folder}/{name}.json", "w") as file:
        json.dump({"question": question, "where": where, "answer": answer, "problem": problem,
                   "cost": cost, "seconds": seconds}, file, indent=1, ensure_ascii=False)
    return answer, problem, cost, seconds


def answer_to(options, purse, song, question, where, name, **more):
    """A new answer, or the saved one with --again; None when none was saved."""
    if not options.again:
        return ask(options, purse, song, question, where, name, **more)
    try:
        with open(f"{options.folder}/{name}.json") as file:
            saved = json.load(file)
    except FileNotFoundError:
        return None
    return tuple(saved[key] for key in ("answer", "problem", "cost", "seconds"))


def extra(options, purse, request, song, number):
    """One of the ready-made requests."""
    question, where, bars = EXTRAS[request, song]
    name, path, reserve, hidden = f"{request}-{song}-{number}", None, RESERVE, []
    if request == "mistakes":
        path = plant(options, song)
    elif request != "fingering":
        stored = sorted(place for place in chord_names(SONGS[song]) if place[0] <= bars[1])
        # All of them, or every second one, to see that the others stay.
        hidden = stored if request == "chords" else stored[::2]
        path = hide_names(options, song, request, hidden)
        if request == "chords":
            question += ", ".join(f"{bar}@{place:g}" for bar, place in hidden)
            reserve = LONG_RESERVE
    done = answer_to(options, purse, song, question, where, name, path=path, reserve=reserve)
    if not done:
        return None
    answer, problem, cost, seconds = done
    result = {"request": request, "song": song, "cost": cost, "seconds": seconds, "kept": None, "right": None,
              "asked": not problem.startswith("not asked"), "wrong": [problem]}
    more = ""
    if answer:
        out = f"{options.folder}/{name}.gp5"
        if request == "fingering":
            result["wrong"], count = judge_fingering(answer, out, bars)
            more = f"  {count} fingers"
        elif request == "mistakes":
            result["wrong"], count, others = judge_mistakes(song, answer)
            more = f"  {count} of 5 found, {len([o for o in others if not o.startswith('MISSED')])} others" + (
                ": " + " | ".join(o[:110] for o in others) if others else "")
        else:
            result["wrong"], result["right"], odd = judge_names(request, song, hidden, answer, out)
            more = "  {} of {} names right".format(*result["right"]) + (": " + "; ".join(odd[:6]) if odd else "")
        if not answer["said"].strip():
            result["wrong"].append("no explanation")
    print(f"{'FAIL' if result['wrong'] else 'pass'}  {name:27} {seconds:4.0f} s  ${cost:.3f}{more}"
          + ("  " + " | ".join(result["wrong"]) if result["wrong"] else ""), flush=True)
    return result


def edit(options, purse, request, song, number, originals):
    question, where, bars = EDITS[request, song]
    name = f"{request}-{song}-{number}"
    done = answer_to(options, purse, song, question, where, name)
    if not done:
        return None
    answer, problem, cost, seconds = done
    result = {"request": request, "song": song, "cost": cost, "seconds": seconds, "kept": None, "right": None,
              "asked": not problem.startswith("not asked")}
    if answer:
        after = read_song(f"{options.folder}/{name}.gp5") if answer["changes"] else originals[song]
        wrong = judge(request, song, answer, originals[song], after)
        if request == "simplify" and answer["changes"]:
            result["kept"] = kept(originals[song][bars[0]], after[bars[0]])
    else:
        wrong = [problem]
    result["wrong"] = wrong
    more = ""
    if result["kept"]:
        (tune, tunes), (bass, basses) = result["kept"]
        more = f"  tune kept {tune}/{tunes}, bass {bass}/{basses}"
    print(f"{'FAIL' if wrong else 'pass'}  {name:27} {seconds:4.0f} s  ${cost:.3f}{more}"
          + ("  " + " | ".join(wrong) if wrong else ""), flush=True)
    return result


def cache(options, purse):
    """Two questions about one song: how much of the first message comes from the cache?"""
    questions = ["Which key is this song in? One sentence.", "How many sections has it? One sentence."]
    usages = []
    for number, question in enumerate(questions, 1):
        answer, problem, _, _ = ask(options, purse, "soft-spot", question, [], f"cache-{number}")
        if not answer:
            print(f"FAIL  cache: {problem}")
            return False
        usages.append(answer["usage"])
    whole = usages[0]["cached"] + usages[0]["written"]
    share = usages[1]["cached"] / whole if whole else 0
    print(f"{'pass' if share >= 0.9 else 'FAIL'}  cache: {share:.0%} of the first message "
          f"({usages[1]['cached']} of {whole} tokens) came from the cache in the second question")
    return share >= 0.9


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--limit", type=float, help="the most dollars to spend; needed unless --local")
    parser.add_argument("--local", nargs="?", const="http://localhost:1234", metavar="ADDRESS",
                        help="a model server on this Mac instead of OpenAI")
    parser.add_argument("--model")
    parser.add_argument("--only", default="thumps,simplify,ring,cache")
    parser.add_argument("--tries", type=int, default=3)
    parser.add_argument("--again", metavar="FOLDER", help="judge the results saved there")
    parser.add_argument("--workers", type=int, help="how many questions at once (OpenAI 4, local 1)")
    options = parser.parse_args()
    options.model = options.model or ("qwen/qwen4-35b-a3b" if options.local else "gpt-6.2-sol")

    prices = None
    if not options.local and not options.again:
        if not options.limit or options.limit <= 0:
            sys.exit("Say how much may be spent, in dollars: --limit 1.00")
        prices = PRICES.get(options.model)
        if not prices:
            sys.exit(f"No price known for {options.model}: add it to PRICES first.")
        if not os.environ.get("OPENAI_API_KEY"):
            sys.exit("Put the OpenAI key in the environment as OPENAI_API_KEY first.")
    wanted = options.only.split(",")
    if unknown := set(wanted) - {"thumps", "simplify", "ring", "cache", "chords", "fingering", "mistakes",
                                    "intro", "variation"}:
        sys.exit(f"No such check: {', '.join(sorted(unknown))}")

    # Builds it; after that the tool itself is run, so that questions can be asked side by side.
    subprocess.run([f"{ROOT}/scripts/tabtool", "ai-text", SONGS["soft-spot"]], check=True,
                   stdout=subprocess.DEVNULL, cwd=ROOT)
    options.folder = os.path.abspath(
        options.again or f"{ROOT}/out/ai-check/{time.strftime('%Y-%m-%d-%H%M%S')}")
    os.makedirs(options.folder, exist_ok=bool(options.again))
    purse = Purse(options.limit or 0, prices)
    originals = {song: read_song(path) for song, path in SONGS.items()}
    how = "on this Mac" if options.local else f"at most ${options.limit or 0:.2f}"
    print("judged again" if options.again else f"{options.model}, {how}",
          f"results in {os.path.relpath(options.folder, ROOT)}", sep="; ", flush=True)

    good = True
    if "cache" in wanted and prices:
        good = cache(options, purse)
    # The names are asked for once: it is many of them at a time.
    jobs = [(request, song, 1) for request, song in EXTRAS
            if "chords" in wanted and request in ("chords", "names")]
    jobs += [(request, song, number) for number in range(1, options.tries + 1)
             for request, song in [*EDITS, *EXTRAS] if request in wanted and request != "chords"]

    def run(job):
        if job[:2] in EXTRAS:
            return extra(options, purse, *job)
        return edit(options, purse, *job, originals)

    with concurrent.futures.ThreadPoolExecutor(options.workers or (1 if options.local else 4)) as pool:
        results = list(pool.map(run, jobs))
    results = [result for result in results if result]

    print(f"\n{'':10}{'passed':>8}{'seconds':>9}{'dollars':>9}")
    for request in dict.fromkeys(r["request"] for r in results):
        mine = [r for r in results if r["request"] == request]
        print(f"{request:10}{sum(not r['wrong'] for r in mine):>5}/{len(mine)}"
              f"{sum(r['seconds'] for r in mine) / len(mine):>9.0f}{sum(r['cost'] for r in mine):>9.3f}")
    passed = sum(not r["wrong"] for r in results)
    print(f"{'all':10}{passed:>5}/{len(results)}")
    if judged := [r["kept"] for r in results if r["kept"]]:
        whole = sum(tune[0] == tune[1] and bass[0] == bass[1] for tune, bass in judged)
        print(f"simplify kept the whole tune and bass in {whole}/{len(judged)}")
    # Together, as in the experiments: at least 90% of the chords in both songs.
    if named := [r["right"] for r in results if r["request"] == "chords" and r["right"]]:
        right, places = (sum(numbers) for numbers in zip(*named))
        print(f"{right} of {places} chords right, bass included: {right / places:.0%} (90% needed)")
        good = good and right >= 0.9 * places
    if missed := sum(not r["asked"] for r in results):
        print(f"{missed} not asked: the spending limit was reached")
    if prices:
        print(f"spent ${purse.spent:.2f} of at most ${options.limit:.2f}")
    sys.exit(0 if good and passed == len(results) else 1)


if __name__ == "__main__":
    main()
