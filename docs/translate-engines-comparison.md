# Translate engines: Russian → English

Measured on this Mac (Apple Silicon, 128 GB) on 2026-12-10, one model loaded at a time, each sentence translated on its own (as the Sentence splitting patch sends them), straight from each engine's worker module (`python/engines/`), without the app's other patches. Decoding is greedy for all. The sentences: the first verses of Genesis 1 (`SampleText.sentences`) and sermon-style speech written for this test.

## Speed and memory

| Engine | Load (cached weights) | Per sentence: median | mean | slowest | Memory at peak | Download |
|---|---|---|---|---|---|---|
| MADLAD-400 10B (PyTorch, Metal, bf16) | 10.7 s | 0.86 s | 0.90 s | 1.78 s | 21.6 GB | 42.9 GB |
| TranslateGemma 12B (MLX, 4-bit) | 1.8 s | 0.49 s | 0.51 s | 1.05 s | 7.1 GB | 6.7 GB |
| TranslateGemma 27B (MLX, 4-bit) | 2.5 s | 0.97 s | 0.95 s | 1.99 s | 15.6 GB | 15.2 GB |
| HY-MT1.5 7B (MLX, 8-bit) | 2.7 s | 0.42 s | 0.41 s | 0.87 s | 8.2 GB | 8.0 GB |
| HY-MT1.5 7B (MLX, 4-bit) | 1.2 s | 0.23 s | 0.23 s | 0.49 s | 4.6 GB | 4.2 GB |

Times are for the whole sentence; the app shows it word by word as it is decoded.

## Read of the quality

My read, from these 21 sentences only: a first look, not a test set. Judge the side-by-side below yourself.

- **MADLAD-400 10B** (the standard) translates Genesis word for word as the King James Bible has it ("the gathering together of the waters called he Seas"): it learned the Bible by heart. On the sermon it is accurate and plain, with small slips ("not just a nice word" for «не просто красивые слова») and a filler sentence kept literally ("you and I, uh"). The slowest to load and by far the largest.
- **TranslateGemma 27B** reads best: natural modern English, every sermon sentence right, including the long Nicodemus one, and «твердь» as "firmament". It adds small things now and then ("God said to them", "I believe"). About as fast as MADLAD a sentence, with 70% of its memory and a third of its download.
- **TranslateGemma 12B** is fluent and twice as fast, but got the meaning of the Nicodemus sentence wrong (it invented a quote: "No one can be born of flesh, but one must be born of the Spirit") and added "and sisters" to «братьев».
- **HY-MT1.5 7B, 8-bit** is the fastest of the full-quality ones and its English is natural and cleans up spoken filler well ("Well, actually, we already discussed this…"). But it made two meaning errors: «твердь» as "the earth", and «побежал ему навстречу» (ran to meet him) as "went to meet him halfway".
- **HY-MT1.5 7B, 4-bit** is fastest and smallest but loses more: "a firm mass" for «твердь», "fill the seas with creatures" (invented), "went to meet him right away", and it turned the filler sentence into a question.
- All five gave "Amen." for «Аминь.» (in the app the Short replies patch answers that one without the model), and none added a verse number or any commentary.

For Russian → English sermons: TranslateGemma 27B looks like the best quality at MADLAD's speed and less memory; HY-MT 8-bit if speed matters most and a meaning error now and then is acceptable. MADLAD remains the standard.

## Outputs, side by side

### 1. В начале сотворил Бог небо и землю.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | In the beginning God created the heavens and the earth. | 0.68 |
| Gemma 12B | In the beginning, God created the heavens and the earth. | 0.27 |
| Gemma 27B | In the beginning, God created the heavens and the earth. | 0.57 |
| HY-MT 8-bit | In the beginning, God created the heaven and the earth. | 0.26 |
| HY-MT 4-bit | In the beginning, God created the heaven and the earth. | 0.14 |

### 2. Земля же была безвидна и пуста, и тьма над бездною, и Дух Божий носился над водою.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And the earth was without form, and void: and darkness was upon the face of the deep. And the Spirit of God was hovering over the waters. | 1.35 |
| Gemma 12B | The earth was formless and empty, and darkness was over the face of the deep. And the Spirit of God was hovering over the water. | 0.56 |
| Gemma 27B | Now the earth was formless and empty, darkness covered the face of the deep, and the Spirit of God was hovering over the waters. | 1.09 |
| HY-MT 8-bit | The earth was empty and desolate, and darkness covered the abyss; the Spirit of God was hovering over the waters. | 0.46 |
| HY-MT 4-bit | The earth was empty and desolate, and darkness covered the abyss; the Spirit of God was hovering over the waters. | 0.26 |

### 3. И сказал Бог: да будет свет.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God said, Let there be light. | 0.49 |
| Gemma 12B | And God said, "Let there be light." | 0.30 |
| Gemma 27B | And God said, “Let there be light.” | 0.51 |
| HY-MT 8-bit | And God said, “Let there be light.” | 0.22 |
| HY-MT 4-bit | And God said, “Let there be light.” | 0.13 |

### 4. И стал свет.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And there was light. | 0.25 |
| Gemma 12B | And there was light. | 0.23 |
| Gemma 27B | And there was light. | 0.34 |
| HY-MT 8-bit | And light was created. | 0.14 |
| HY-MT 4-bit | And light was made. | 0.08 |

### 5. И увидел Бог свет, что он хорош, и отделил Бог свет от тьмы.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God saw the light, that it was good: and God separated the light from the darkness. | 0.86 |
| Gemma 12B | And God saw the light, that it was good, and God separated the light from the darkness. | 0.56 |
| Gemma 27B | And God saw the light, that it was good, and God separated the light from the darkness. | 0.82 |
| HY-MT 8-bit | And God saw that the light was good, and God separated the light from the darkness. | 0.35 |
| HY-MT 4-bit | And God saw that the light was good, and God separated the light from the darkness. | 0.20 |

### 6. И назвал Бог свет днем, а тьму ночью.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God called the light Day, and the darkness he called Night. | 0.59 |
| Gemma 12B | And God called the light "day," and the darkness "night." | 0.42 |
| Gemma 27B | And God called the light “day,” and the darkness He called “night.” | 0.70 |
| HY-MT 8-bit | And God called the light day, and the darkness night. | 0.26 |
| HY-MT 4-bit | And God called the light day, and the darkness night. | 0.15 |

### 7. И был вечер, и было утро: день один.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And there was evening, and there was morning, the first day. | 0.52 |
| Gemma 12B | And there was evening, and there was morning: the first day. | 0.40 |
| Gemma 27B | And there was evening, and there was morning: the first day. | 0.63 |
| HY-MT 8-bit | There was evening, and there was morning: it was day one. | 0.40 |
| HY-MT 4-bit | There was evening, and there was morning: it was day one. | 0.17 |

### 8. И сказал Бог: да будет твердь посреди воды, и да отделяет она воду от воды.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God said, Let there be a firmament in the midst of the waters, and let it divide the waters from the waters. | 1.08 |
| Gemma 12B | And God said, "Let there be a firmament between the waters to separate water from water." | 0.49 |
| Gemma 27B | And God said, “Let there be a firmament in the midst of the waters, and let it separate the waters from the waters.” | 1.07 |
| HY-MT 8-bit | And God said: “Let there be a firmament in the midst of the waters, to separate the waters from the waters.” | 0.49 |
| HY-MT 4-bit | And God said: “Let there be a firm mass in the midst of the waters, to separate the waters from the waters.” | 0.28 |

### 9. И создал Бог твердь, и отделил воду, которая под твердью, от воды, которая над твердью.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God made the firmament, and divided the waters that were under the firmament from the waters that were above the firmament. | 1.00 |
| Gemma 12B | And God created the firmament and separated the water that was below the firmament from the water that was above it. | 0.57 |
| Gemma 27B | And God created the firmament and divided the waters which were under the firmament from the waters which were above it. | 0.97 |
| HY-MT 8-bit | And God created the earth and separated the water that was beneath the earth from the water that was above it. | 0.42 |
| HY-MT 4-bit | And God created the earth and separated the water that was beneath it from the water that was above it. | 0.23 |

### 10. И назвал Бог сушу землею, а собрание вод назвал морями.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God called the dry land Earth, and the gathering together of the waters called he Seas. | 0.77 |
| Gemma 12B | And God called the dry ground "land," and the gathered waters He called "seas." | 0.45 |
| Gemma 27B | And God called the dry land “Earth,” and the gathering of waters He called “Seas.” | 0.82 |
| HY-MT 8-bit | And God called the dry part of the earth “land,” and the gathered waters he called “seas.” | 0.42 |
| HY-MT 4-bit | And God called the dry land “earth,” and the collections of water he called “seas.” | 0.22 |

### 11. И сказал Бог: да произрастит земля зелень, траву, сеющую семя, дерево плодовитое, приносящее по роду своему плод, в котором семя его на земле.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God said, Let the earth bring forth grass, herb yielding seed, and fruit tree yielding fruit after his kind, whose seed is in itself, upon the earth: and it was so. | 1.56 |
| Gemma 12B | And God said, "Let the earth sprout vegetation: seed-bearing plants and trees bearing fruit, each containing its own seed, upon the earth." | 0.69 |
| Gemma 27B | And God said, “Let the earth bring forth vegetation: plants yielding seed, and trees bearing fruit in which is their seed, each according to its kind, upon the earth.” | 1.35 |
| HY-MT 8-bit | And God said: “Let the earth produce green grass, herbs that bear seed, and fruit trees that bear fruit of their kind, with seeds inside their fruit, on the earth.” | 0.67 |
| HY-MT 4-bit | And God said: “Let the earth produce greenery, herbs that bear seed, and fruit trees that yield fruit of their kind, with the seed thereof in them on the earth.” | 0.39 |

### 12. И благословил их Бог, говоря: плодитесь и размножайтесь, и наполняйте воды в морях, и птицы да размножаются на земле.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | And God blessed them, saying, Be fruitful, and multiply, and replenish the waters in the seas; and let fowl multiply in the earth. | 1.39 |
| Gemma 12B | And God blessed them, saying, "Be fruitful and multiply, and fill the waters in the seas, and let the birds multiply on the earth." | 0.68 |
| Gemma 27B | And God blessed them, and God said to them, “Be fruitful and multiply, and fill the waters in the seas, and let the birds multiply on the earth.” | 1.28 |
| HY-MT 8-bit | And God blessed them, saying: “Be fruitful and multiply, and fill the waters of the seas; and let the birds multiply on the earth.” | 0.56 |
| HY-MT 4-bit | And God blessed them, saying: “Be fruitful and multiply, and fill the seas with creatures, and let the birds multiply on the earth.” | 0.31 |

### 13. Братья и сёстры, сегодня мы с вами откроем Евангелие от Иоанна, третью главу, и поговорим о том, что значит родиться свыше.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | Brothers and sisters, today we will open the Gospel of John, the third chapter, and talk about what it means to be born again. | 1.06 |
| Gemma 12B | Brothers and sisters, today we will open the Gospel of John, chapter three, and talk about what it means to be born again. | 0.66 |
| Gemma 27B | Brothers and sisters, today we will open the Gospel of John, chapter three, and discuss what it means to be born again. | 1.06 |
| HY-MT 8-bit | Brothers and sisters, today we will open the Gospel of John, chapter three, and discuss what it means to be born from above. | 0.52 |
| HY-MT 4-bit | Brothers and sisters, today we will read the Gospel of John, chapter three, and discuss what it means to be “born from above”. | 0.31 |

### 14. Когда Никодим пришёл к Иисусу ночью, он не понимал, как человек может родиться, будучи стар, и Господь ответил ему, что рождённое от плоти есть плоть, а рождённое от Духа есть дух.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | When Nicodemus came to Jesus at night, he did not understand how a man could be born when he was old, and the Lord answered him that what is born of the flesh is flesh, and what is born of the Spirit is spirit. | 1.78 |
| Gemma 12B | When Nicodemus came to Jesus at night, he did not understand how a person could be born when already old. And Jesus replied to him, "No one can be born of flesh, but one must be born of the Spirit." | 1.05 |
| Gemma 27B | When Nicodemus came to Jesus at night, he did not understand how a person could be born when they are already old. The Lord replied to him that what is born of the flesh is flesh, and what is born of the Spirit is spirit. | 1.99 |
| HY-MT 8-bit | When Nicodemus came to Jesus at night, he did not understand how a person could be born in old age. The Lord replied to him that what is born of flesh is flesh, and what is born of the Spirit is the Spirit. | 0.87 |
| HY-MT 4-bit | When Nicodemus came to Jesus at night, he did not understand how a person could be born again in old age. The Lord replied that what is born of flesh is flesh, and what is born of the Spirit is the Spirit. | 0.49 |

### 15. Я хочу, чтобы каждый из нас сегодня задал себе вопрос: где я нахожусь в своих отношениях с Богом, и что мешает мне довериться Ему полностью?

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | I want each of us to ask ourselves today: where am I in my relationship with God, and what is preventing me from trusting him completely? | 1.26 |
| Gemma 12B | I want each of us to ask ourselves today: where do I stand in my relationship with God, and what is preventing me from fully trusting Him? | 0.70 |
| Gemma 27B | I want each of us to ask ourselves today: where are we in our relationship with God, and what prevents us from fully trusting Him? | 1.38 |
| HY-MT 8-bit | I want each of us to ask ourselves today: where do I stand in my relationship with God, and what is preventing me from trusting Him completely? | 0.56 |
| HY-MT 4-bit | I want each of us to ask ourselves today: where do I stand in my relationship with God, and what is preventing me from trusting Him completely? | 0.32 |

### 16. Помните, как в прошлое воскресенье мы говорили о блудном сыне?

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | Remember how last Sunday we talked about the prodigal son? | 0.55 |
| Gemma 12B | Do you remember how last Sunday we talked about the prodigal son? | 0.41 |
| Gemma 27B | Do you remember when we talked about the prodigal son last Sunday? | 0.90 |
| HY-MT 8-bit | Do you remember how last Sunday we talked about the prodigal son? | 0.30 |
| HY-MT 4-bit | Remember how we talked about the prodigal son last Sunday? | 0.16 |

### 17. Отец не ждал, пока сын исправится, он побежал ему навстречу.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | The father did not wait for his son to improve, he ran to meet him. | 0.66 |
| Gemma 12B | The father didn't wait for his son to change; he ran to meet him. | 0.47 |
| Gemma 27B | The father didn’t wait for his son to make amends; he ran to meet him. | 0.99 |
| HY-MT 8-bit | The father didn’t wait for his son to change; he went to meet him halfway. | 0.35 |
| HY-MT 4-bit | The father didn’t wait for his son to change his ways; he went to meet him right away. | 0.23 |

### 18. Давайте помолимся за наших братьев, которые сейчас находятся в больнице, и за семьи, которые переживают трудные времена.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | Let us pray for our brothers who are now in the hospital and for the families who are going through difficult times. | 0.88 |
| Gemma 12B | Let us pray for our brothers and sisters who are currently in the hospital, and for the families who are going through difficult times. | 0.60 |
| Gemma 27B | Let us pray for our brothers who are currently in the hospital, and for the families who are going through difficult times. | 1.03 |
| HY-MT 8-bit | Let us pray for our brothers who are currently in the hospital, and for the families who are going through difficult times. | 0.46 |
| HY-MT 4-bit | Let us pray for our brothers who are currently in the hospital, and for the families who are going through difficult times. | 0.27 |

### 19. Он сказал: «Я есмь путь и истина и жизнь», и это не просто красивые слова, это обещание.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | He said, “I am the way, the truth, and the life,” and that’s not just a nice word, it’s a promise. | 1.17 |
| Gemma 12B | He said, "I am the way, the truth, and the life," and this is not merely eloquent phrasing, but a promise. | 0.61 |
| Gemma 27B | He said, “I am the way, the truth, and the life,” and these are not merely beautiful words; they are a promise. | 1.21 |
| HY-MT 8-bit | He said, “I am the way, and the truth, and the life,” and these are not just beautiful words—they are a promise. | 0.54 |
| HY-MT 4-bit | He said, “I am the way and the truth and the life,” and these are not just beautiful words—they are a promise. | 0.28 |

### 20. Ну вот, значит, как бы, мы с вами, э-э, уже говорили про это в прошлый раз.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | Well, so, you and I, uh, we talked about this last time. | 0.81 |
| Gemma 12B | Well, as I was saying, we talked about this last time. | 0.38 |
| Gemma 27B | So, as we were saying, we’ve already discussed this, I believe, last time. | 0.90 |
| HY-MT 8-bit | Well, actually, we already discussed this matter together last time. | 0.27 |
| HY-MT 4-bit | Well, I mean, we kind of talked about this last time, didn’t we? | 0.21 |

### 21. Аминь.

| Engine | Translation | Seconds |
|---|---|---|
| MADLAD 10B | Amen. | 0.16 |
| Gemma 12B | Amen. | 0.16 |
| Gemma 27B | Amen. | 0.27 |
| HY-MT 8-bit | Amen. | 0.11 |
| HY-MT 4-bit | Amen. | 0.06 |

