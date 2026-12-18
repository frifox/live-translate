# Where one participation ends and the next begins

What was said in a poem or a song is poor context for translating the sermon after it. The app (`Sources/LiveTranslateKit/Participations.swift`) starts the translator's context over where it hears a new participation begin:

1. **A song starts or ends:** macOS's own sound classifier (SoundAnalysis), in 3 s windows; 6 of the last 7 windows must agree.
2. **Another voice after a pause:** a pause of 2 s or more, and a voiceprint of the 11 s after it less than 0.975 alike (cosine) to the 30 s before. The voiceprint is the speaker encoder inside Qwen3-TTS's weights, so this needs that engine installed. A voice that changes without a pause changes nothing: a poem said by a group is one participation.
3. **Context ↺**, the button beside Translate's Stop: by hand.

Tested on 2026-12-18 on an M5 Max, on one whole Thanksgiving service of 2 h 4 min, through the app's own listener. Where its participations begin was read from the transcript, not listened to. The recording isn't in the repository.

| | Result |
|---|---|
| Songs | every block of songs found, start and end; known about 10 s later, at most 60 s |
| Taken for songs | the music closing a video, and the music after the service; the opening song was cut in two |
| A new speaker with no song between | 4 of 7 |
| Inside the two sermons (13 and 10 min) | no starts |
| Open prayer, one person after another | 5 starts |
| A 7-minute video of many people speaking in turn | one participation |

- **Missed:** the leader to other speakers at 51:09 and 63:27, and to the closing speaker (119:55). Their voices are 0.98 alike to the leader's; listening longer didn't help. 0.986 would have found the first two in this recording, and was not taken: it would be fitted to it.
- **A poem or sermon by the person who spoke just before** can't be heard as new.
- **No poem said by a group** is in this recording: the video stands in for one. Pauses of 2 s between its readers would split it.
- **The first sentence or two** after a change are translated with the old context: a change is known about 10 s after it.
- Two sermons recorded on their own (61 min) gave no false change of voice, with pauses in them of up to 5 s.
- The classifier takes 13 s for the two hours; the voiceprint's worker takes about 180 MB.
