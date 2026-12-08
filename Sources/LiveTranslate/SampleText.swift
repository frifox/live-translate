/// Text to preview the panes' settings on while they have none of their own:
/// Genesis 1 in the Russian Synodal translation (1876) for the captions, and
/// in the King James Version (1611) for the translation; both public domain.
enum SampleText {
    /// Its sentences, as captions come: a verse may hold two ("...да будет
    /// свет. И стал свет."), and a sentence may run on into the next verse
    /// ("...и годов; и да будут они...").
    static let sentences = split(verses)

    private static func split(_ verses: [String]) -> [String] {
        let text = verses.joined(separator: " ")
        var sentences: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if ".!?".contains(character) {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { sentences.append(rest) }
        return sentences
    }

    private static let verses = [
        "В начале сотворил Бог небо и землю.",
        "Земля же была безвидна и пуста, и тьма над бездною, и Дух Божий носился над водою.",
        "И сказал Бог: да будет свет. И стал свет.",
        "И увидел Бог свет, что он хорош, и отделил Бог свет от тьмы.",
        "И назвал Бог свет днем, а тьму ночью. И был вечер, и было утро: день один.",
        "И сказал Бог: да будет твердь посреди воды, и да отделяет она воду от воды.",
        "И создал Бог твердь, и отделил воду, которая под твердью, от воды, которая над твердью. И стало так.",
        "И назвал Бог твердь небом. И был вечер, и было утро: день второй.",
        "И сказал Бог: да соберется вода, которая под небом, в одно место, и да явится суша. И стало так.",
        "И назвал Бог сушу землею, а собрание вод назвал морями. И увидел Бог, что это хорошо.",
        "И сказал Бог: да произрастит земля зелень, траву, сеющую семя, дерево плодовитое, приносящее по роду "
            + "своему плод, в котором семя его на земле. И стало так.",
        "И произвела земля зелень, траву, сеющую семя по роду ее, и дерево, приносящее плод, в котором семя "
            + "его по роду его. И увидел Бог, что это хорошо.",
        "И был вечер, и было утро: день третий.",
        "И сказал Бог: да будут светила на тверди небесной для отделения дня от ночи, и для знамений, и "
            + "времен, и дней, и годов;",
        "и да будут они светильниками на тверди небесной, чтобы светить на землю. И стало так.",
        "И создал Бог два светила великие: светило большее, для управления днем, и светило меньшее, для "
            + "управления ночью, и звезды;",
        "и поставил их Бог на тверди небесной, чтобы светить на землю,",
        "и управлять днем и ночью, и отделять свет от тьмы. И увидел Бог, что это хорошо.",
        "И был вечер, и было утро: день четвертый.",
        "И сказал Бог: да произведет вода пресмыкающихся, душу живую; и птицы да полетят над землею, по "
            + "тверди небесной.",
        "И сотворил Бог рыб больших и всякую душу животных пресмыкающихся, которых произвела вода, по роду их, "
            + "и всякую птицу пернатую по роду ее. И увидел Бог, что это хорошо.",
        "И благословил их Бог, говоря: плодитесь и размножайтесь, и наполняйте воды в морях, и птицы да "
            + "размножаются на земле.",
        "И был вечер, и было утро: день пятый.",
        "И сказал Бог: да произведет земля душу живую по роду ее, скотов, и гадов, и зверей земных по роду их. "
            + "И стало так.",
        "И создал Бог зверей земных по роду их, и скот по роду его, и всех гадов земных по роду их. И увидел "
            + "Бог, что это хорошо.",
        "И сказал Бог: сотворим человека по образу Нашему по подобию Нашему, и да владычествуют они над рыбами "
            + "морскими, и над птицами небесными, и над скотом, и над всею землею, и над всеми гадами, "
            + "пресмыкающимися по земле.",
        "И сотворил Бог человека по образу Своему, по образу Божию сотворил его; мужчину и женщину сотворил их.",
        "И благословил их Бог, и сказал им Бог: плодитесь и размножайтесь, и наполняйте землю, и обладайте ею, "
            + "и владычествуйте над рыбами морскими, и над птицами небесными, и над всяким животным, "
            + "пресмыкающимся по земле.",
        "И сказал Бог: вот, Я дал вам всякую траву, сеющую семя, какая есть на всей земле, и всякое дерево, у "
            + "которого плод древесный, сеющий семя; — вам сие будет в пищу;",
        "а всем зверям земным, и всем птицам небесным, и всякому гаду, пресмыкающемуся по земле, в которых "
            + "душа живая, дал Я всю зелень травную в пищу. И стало так.",
        "И увидел Бог все, что Он создал, и вот, хорошо весьма. И был вечер, и было утро: день шестой.",
    ]

    /// The English (King James, its sentences cut where the Russian's are),
    /// one for each of `sentences`, so the two line up.
    static let english = [
        "In the beginning God created the heaven and the earth.",
        "And the earth was without form, and void; and darkness was upon the face of the deep, "
            + "and the Spirit of God moved upon the face of the waters.",
        "And God said, Let there be light.",
        "And there was light.",
        "And God saw the light, that it was good: and God divided the light from the darkness.",
        "And God called the light Day, and the darkness he called Night.",
        "And the evening and the morning were the first day.",
        "And God said, Let there be a firmament in the midst of the waters, "
            + "and let it divide the waters from the waters.",
        "And God made the firmament, and divided the waters which were under the firmament "
            + "from the waters which were above the firmament.",
        "And it was so.",
        "And God called the firmament Heaven.",
        "And the evening and the morning were the second day.",
        "And God said, Let the waters under the heaven be gathered together unto one place, "
            + "and let the dry land appear.",
        "And it was so.",
        "And God called the dry land Earth; and the gathering together of the waters called he Seas.",
        "And God saw that it was good.",
        "And God said, Let the earth bring forth grass, the herb yielding seed, and the fruit tree "
            + "yielding fruit after his kind, whose seed is in itself, upon the earth.",
        "And it was so.",
        "And the earth brought forth grass, and herb yielding seed after his kind, and the tree yielding "
            + "fruit, whose seed was in itself, after his kind.",
        "And God saw that it was good.",
        "And the evening and the morning were the third day.",
        "And God said, Let there be lights in the firmament of the heaven to divide the day from the night; "
            + "and let them be for signs, and for seasons, and for days, and years; and let them be for lights "
            + "in the firmament of the heaven to give light upon the earth.",
        "And it was so.",
        "And God made two great lights; the greater light to rule the day, and the lesser light to rule "
            + "the night: he made the stars also; and God set them in the firmament of the heaven to give light "
            + "upon the earth, and to rule over the day and over the night, and to divide the light from the darkness.",
        "And God saw that it was good.",
        "And the evening and the morning were the fourth day.",
        "And God said, Let the waters bring forth abundantly the moving creature that hath life, "
            + "and fowl that may fly above the earth in the open firmament of heaven.",
        "And God created great whales, and every living creature that moveth, which the waters brought "
            + "forth abundantly, after their kind, and every winged fowl after his kind.",
        "And God saw that it was good.",
        "And God blessed them, saying, Be fruitful, and multiply, and fill the waters in the seas, "
            + "and let fowl multiply in the earth.",
        "And the evening and the morning were the fifth day.",
        "And God said, Let the earth bring forth the living creature after his kind, cattle, "
            + "and creeping thing, and beast of the earth after his kind.",
        "And it was so.",
        "And God made the beast of the earth after his kind, and cattle after their kind, and every thing "
            + "that creepeth upon the earth after his kind.",
        "And God saw that it was good.",
        "And God said, Let us make man in our image, after our likeness: and let them have dominion over "
            + "the fish of the sea, and over the fowl of the air, and over the cattle, and over all the earth, "
            + "and over every creeping thing that creepeth upon the earth.",
        "So God created man in his own image, in the image of God created he him; "
            + "male and female created he them.",
        "And God blessed them, and God said unto them, Be fruitful, and multiply, and replenish the earth, "
            + "and subdue it: and have dominion over the fish of the sea, and over the fowl of the air, "
            + "and over every living thing that moveth upon the earth.",
        "And God said, Behold, I have given you every herb bearing seed, which is upon the face of all "
            + "the earth, and every tree, in the which is the fruit of a tree yielding seed; to you it shall be "
            + "for meat; and to every beast of the earth, and to every fowl of the air, and to every thing that "
            + "creepeth upon the earth, wherein there is life, I have given every green herb for meat.",
        "And it was so.",
        "And God saw every thing that he had made, and, behold, it was very good.",
        "And the evening and the morning were the sixth day.",
    ]
}
