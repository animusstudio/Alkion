#!/usr/bin/env python3
"""Writes the silent sound of the rest-end alert on iOS.

iOS has no "vibrate only" for a notification: one without a sound does not
vibrate, by the reports of other developers. The alert must not be heard, as on
Android, so it plays this half second of silence. iOS takes only aiff, wav or
caf files shorter than 30 seconds.
"""
import wave
from pathlib import Path

RATE = 8000

path = Path(__file__).resolve().parents[1] / 'ios/Runner/silent_alert.wav'
with wave.open(str(path), 'wb') as sound:
    sound.setnchannels(1)
    sound.setsampwidth(2)
    sound.setframerate(RATE)
    sound.writeframes(bytes(RATE))
