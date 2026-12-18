# Where one participation ends and the next begins

What was said in a poem or a song is poor context for translating the sermon after it. The app (`Sources/LiveTranslateKit/Participations.swift`) starts the translator's context over where it hears a new participation begin:

1. **A song starts or ends:** macOS's own sound classifier (SoundAnalysis), in 3 s windows; 6 of the last 7 windows must agree.
2. **Another voice after a pause:** a pause of 2 s or more, and a voiceprint of the 11 s after it less than 0.987 alike (cosine) to the 30 s before. The voiceprint is the speaker encoder inside Qwen3-TTS's weights, so this needs that engine installed. A voice that changes without a pause changes nothing: a poem said by a group is one participation.
3. **The timer** beside Translate's Stop, clicked: by hand.

Tested on 2026-12-18 on an M5 Max, on one whole Thanksgiving service of 2 h 4 min, through the app's own listener. Where its participations begin was read from the transcript, not listened to. The recording isn't in the repository.

| | Result |
|---|---|
| Songs | every block of songs found, start and end; known about 10 s later, at most 60 s |
| Taken for songs | the music closing a video, and the music after the service; the opening song was cut in two |
| A new speaker with no song between | 7 of 7 (4 with the first cut-off, 0.975) |
| Inside the two sermons (13 and 10 min) | no starts |
| Open prayer, one person after another | 6 starts |
| A 7-minute video of many people speaking in turn | one participation |

- **The cut-off:** 0.975 at first, from two sermons alone. A second service (1 h 42 min) missed the leader handing over to another brother after a pause of 6 s (11:44): their voices are 0.9825 alike, and longer audio doesn't tell them apart better. Within one person's speech, at 656 places in seven long stretches of both services and both sermons, all but one were 0.9898 alike or more; the one is a speaker turning to prayer, with no pause. The real changes 0.975 missed were 0.978 to 0.984. So 0.987, between them. It was chosen on these recordings, and not tried on others yet.
- **With it, the second service** starts at 11:44, 18:41 (the first sermon), 34:17 (a prayer), 35:01 and 90:17 (the leader again), and at its songs; nothing inside its sermon.
- **A poem or sermon by the person who spoke just before** can't be heard as new.
- **No poem said by a group** is in this recording: the video stands in for one. Pauses of 2 s between its readers would split it.
- **The first sentence or two** after a change are translated with the old context: a change is known about 10 s after it.
- Two sermons recorded on their own (61 min) gave no false change of voice, with pauses in them of up to 5 s.
- The classifier takes 13 s for the two hours; the voiceprint's worker takes about 180 MB.
