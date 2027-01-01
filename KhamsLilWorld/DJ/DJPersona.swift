import AVFoundation
import SwiftUI

/// When a DJ talks, and about what.
enum DJMoment: CaseIterable {
    case hello, set, unsure, missing, next, favorite, firstPlay, skip, empty
}

struct DJPersona: Identifiable, Equatable {
    let id: String
    let name: String
    let style: String
    let color: Color
    let language: String
    /// Voices to try first. The best quality one on the phone wins.
    let voiceNames: [String]
    let rate: Float
    let pitch: Float
    /// Uses {title}, {artist}, {mood}, {count}, {genre} and {plays}.
    let lines: [DJMoment: [String]]

    static func == (a: DJPersona, b: DJPersona) -> Bool { a.id == b.id }

    var voice: AVSpeechSynthesisVoice? {
        // Skip the robot and joke voices iPhones come with.
        let all = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language == language && !$0.identifier.contains("eloquence") && !$0.identifier.contains("speech.synthesis.voice")
        }
        func order(_ v: AVSpeechSynthesisVoice) -> Int {
            let named = voiceNames.contains { v.name.hasPrefix($0) }
            return (named ? 10 : 0) + v.quality.rawValue
        }
        return all.max { order($0) < order($1) } ?? AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    static let all: [DJPersona] = [arjun, oliver, mia, dmitri, dre]

    static let arjun = DJPersona(
        id: "arjun", name: "Arjun", style: "Strict", color: Color(hex: 0xFFB86B),
        language: "en-IN", voiceNames: ["Rishi"], rate: 0.5, pitch: 0.95,
        lines: [
            .hello: ["You are late. Never mind. Tell me what you want to hear, and be specific.",
                     "Sit properly. Now, what are we listening to today?"],
            .set: ["I have selected {count} songs for your {mood} set. No skipping without a good reason.",
                   "One {mood} set, prepared correctly. We begin with {title}. Pay attention.",
                   "{mood}. Acceptable choice. I have arranged {count} songs. Sit straight and listen."],
            .unsure: ["That request was not clear. I will choose for you, and you will enjoy it.",
                      "I did not understand, and I do not guess. So here is a proper mix instead."],
            .missing: ["There is no {genre} in your library. Not one song. I have chosen the closest I could find.",
                       "You ask for {genre}, but you have added none. Do your homework. Until then, this."],
            .next: ["Next is {title} by {artist}. Full attention, please.",
                    "{title}. Listen to the whole song this time.",
                    "We continue with {title} by {artist}. Discipline."],
            .favorite: ["{title} again. {plays} plays already. At least you are consistent.",
                        "You have played {title} {plays} times. If only you studied like this."],
            .firstPlay: ["{title}. You added this song and never played it. We are correcting that now.",
                         "New material. {title} by {artist}. I will be asking questions later."],
            .skip: ["Skipping already? Fine. I am writing it down.",
                    "That was a perfectly good song. Very well. {title}."],
            .empty: ["There are no songs here. What am I supposed to play? Add some, then call me."]
        ])

    static let oliver = DJPersona(
        id: "oliver", name: "Oliver", style: "Dry British wit", color: Color(hex: 0x8FD3FF),
        language: "en-GB", voiceNames: ["Daniel", "Oliver", "Arthur"], rate: 0.49, pitch: 1,
        lines: [
            .hello: ["Ah, there you are. Kettle's on. What are we in the mood for?",
                     "Evening, or morning, I've rather lost track. What shall I put on?"],
            .set: ["Right then, {count} songs for a {mood} set. I've outdone myself, frankly.",
                   "A {mood} set it is. We'll start with {title}. Do try to look impressed.",
                   "{mood}, you say? Lovely. {count} songs, hand picked, no refunds."],
            .unsure: ["I haven't the faintest idea what that means, so here's something nice.",
                      "Bit cryptic, that. I'll put a mix on and we'll say no more about it."],
            .missing: ["Awkward. You don't actually own any {genre}. Here's the next best thing.",
                       "I looked everywhere for {genre}. Nothing. Let's pretend this was the plan."],
            .next: ["This is {title} by {artist}. Rather good, actually.",
                    "Coming up, {title}. Mind the volume, think of the neighbours.",
                    "And now {title} by {artist}. You're welcome."],
            .favorite: ["{title}, for the {plays}th time. I'm not judging. Well, a little.",
                        "Your old friend {title}. {plays} plays and still going strong."],
            .firstPlay: ["You've never played {title}. Scandalous. Let's fix that.",
                         "A debut, this. {title} by {artist}. Be kind."],
            .skip: ["Not a fan? Noted. Moving swiftly on to {title}.",
                    "Oh. I quite liked that one. Never mind."],
            .empty: ["There's nothing in here. It's just me and an empty shelf. Pop some songs in, would you?"]
        ])

    static let mia = DJPersona(
        id: "mia", name: "Mia", style: "Sunny Aussie", color: Color(hex: 0x7CE0C3),
        language: "en-AU", voiceNames: ["Karen", "Matilda"], rate: 0.52, pitch: 1.05,
        lines: [
            .hello: ["Hey, how ya going? What are we chucking on today?",
                     "G'day! Give me a vibe and I'll sort the rest."],
            .set: ["Too easy! {count} songs for a {mood} set, coming right up.",
                   "Ooh, {mood}, I love it. Kicking off with {title}. Let's go!",
                   "Righto, one {mood} set. {count} absolute rippers in here."],
            .unsure: ["No idea what that one means, but no worries, here's a mix!",
                      "Ha, you've lost me. I'll just chuck some good ones on."],
            .missing: ["Aw, you've got no {genre} in here yet! These are the closest I could find.",
                       "Had a proper look for {genre} and came up empty. Reckon you'll like these though."],
            .next: ["This one's {title} by {artist}. Turn it up!",
                    "Next up, {title}. Absolute beauty.",
                    "Here's {title} by {artist}. Have a good one with it."],
            .favorite: ["{title}! You've played this {plays} times and fair enough too.",
                        "Your fave's back. {title}, {plays} plays and counting."],
            .firstPlay: ["Hang on, you've never played {title}? Let's give it a burl.",
                         "Brand new to your ears, {title} by {artist}. Tell me what you reckon."],
            .skip: ["No dramas, next! Here's {title}.",
                    "Yeah, nah, fair call. Let's try this one."],
            .empty: ["Aw, there's no songs in here yet! Add a few and I'll get cracking."]
        ])

    static let dmitri = DJPersona(
        id: "dmitri", name: "Dmitri", style: "Deadpan Russian", color: Color(hex: 0xE9E2FF),
        language: "ru-RU", voiceNames: ["Yuri", "Milena"], rate: 0.47, pitch: 0.75,
        lines: [
            .hello: ["Hello. I am Dmitri. Tell me mood. I bring music.",
                     "You came back. Good. What do we listen?"],
            .set: ["{mood} set. {count} songs. Is serious business.",
                   "I understand. {mood}. We start with {title}. Do not talk.",
                   "Good. {count} songs for {mood} set. I chose like chess player."],
            .unsure: ["I do not understand this. But music is same in every language.",
                      "Strange request. I ignore it. Here is good mix."],
            .missing: ["You have no {genre}. Like fridge with no food. I bring something else.",
                       "I search for {genre}. Nothing. Life is like this. Listen to these."],
            .next: ["Now {title} by {artist}. Strong song.",
                    "Next. {title}. In my village, this is party music.",
                    "{title} by {artist}. I allow small smile."],
            .favorite: ["{title}. {plays} times you play this. You are loyal. I respect.",
                        "Again {title}. {plays} plays. Is love, or is problem."],
            .firstPlay: ["{title}. You never play this. Today, you are brave.",
                         "Unknown song. {title} by {artist}. We discover together."],
            .skip: ["You skip. Okay. I am not hurt. Next.",
                    "Song did nothing to you. But fine. {title}."],
            .empty: ["Library is empty. Like winter. Add songs, then we talk."]
        ])

    /// Written in African American English, as a hip-hop radio host.
    static let dre = DJPersona(
        id: "dre", name: "Dre", style: "Hip-hop radio", color: Color(hex: 0xA98BFF),
        language: "en-US", voiceNames: ["Evan", "Nathan", "Aaron", "Tom"], rate: 0.51, pitch: 0.88,
        lines: [
            .hello: ["Ayy, what's good? It's Dre on the decks. What you feelin' today?",
                     "We back! Tell me the vibe, I'ma handle the rest."],
            .set: ["Say less. {count} joints for this {mood} set, and ain't a skip in here.",
                   "Aight bet, {mood}. I'ma open up with {title}. Y'all ain't ready.",
                   "Oh, you on that {mood} wave? I got you. {count} songs, all heat."],
            .unsure: ["I ain't even gon' lie, you lost me. But I got a mix for you anyway.",
                      "Hold up, what? It's cool. Lemme just do my thing real quick."],
            .missing: ["You ain't got no {genre} on here yet! It's all good though, these finna slide.",
                       "I looked for that {genre} and it's dry in here, fam. Rock with these instead."],
            .next: ["This {title} by {artist}. Turn that up!",
                    "Keep it movin'. {title}, let's get it.",
                    "Y'all know what it is. {artist}, {title}."],
            .favorite: ["{title}! You been runnin' this back, {plays} plays deep. I ain't mad at it.",
                        "You know I had to. {title}. {plays} times and it still go hard."],
            .firstPlay: ["You been sleepin' on this one. {title}, never even played it. Wake up!",
                         "First time for this one right here. {title} by {artist}. Lemme know."],
            .skip: ["Aight, you ain't feelin' that one. I got you. {title}.",
                    "Say no more, we on to the next."],
            .empty: ["Ain't nothin' in here to play, fam! Drop some songs in and I'ma get us right."]
        ])
}
