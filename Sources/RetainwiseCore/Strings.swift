import Foundation

/// The widget's built-in strings (UI and VUI in retainwise.js) in English, French, German and Spanish, plus a few
/// iOS-only lines for voice notes (the widget's versions talk about the browser).
public enum Strings {
    static let table: [String: [String: String]] = [
        "en": [
            "next": "Next", "submit": "Submit", "close": "Close survey", "of": "of", "skip": "Skip", "type": "Type your answer",
            "by": "Powered by", "sent": "Your feedback is on its way.", "privacy": "Privacy notice", "yes": "Yes", "no": "No", "name": "Name", "email": "Email", "phone": "Phone", "stars": "stars",
            "vRecord": "Record a voice note", "vStop": "Stop recording", "vPlay": "Play voice note", "vPause": "Pause voice note",
            "vDelete": "Delete voice note", "vAgain": "Record again", "vNote": "Voice note",
            "vConsent": "Your voice note goes to {org} with your answer and is written out as text.", "vConsentAny": "Your voice note is sent with your answer and written out as text.",
            "vWait": "Allow the microphone to start recording.", "vRec": "Recording. Select Stop recording when you are done.",
            "vDone": "Voice note recorded, {time} long. You can play it, record again or send it.",
            "vMax": "Recording stopped at the 2 minute limit.", "vLeft": "{time} left",
            "vShort": "That was too short. Try again.", "vGone": "Voice note deleted.",
            "vNone": "Microphone not available — type instead.", "vFinish": "Stop the recording first.",
            "vBlockedApp": "Microphone access is off for this app. Turn it on in Settings, or type instead.",
        ],
        "fr": [
            "next": "Suivant", "submit": "Envoyer", "close": "Fermer", "of": "sur", "skip": "Passer", "type": "Votre réponse",
            "by": "Propulsé par", "sent": "Votre avis est en route.", "privacy": "Avis de confidentialité", "yes": "Oui", "no": "Non", "name": "Nom", "email": "E-mail", "phone": "Téléphone", "stars": "étoiles",
            "vRecord": "Enregistrer un message vocal", "vStop": "Arrêter l'enregistrement", "vPlay": "Écouter le message vocal",
            "vPause": "Mettre en pause", "vDelete": "Supprimer le message vocal", "vAgain": "Recommencer", "vNote": "Message vocal",
            "vConsent": "Votre message vocal est envoyé à {org} avec votre réponse, puis transcrit en texte.", "vConsentAny": "Votre message vocal est envoyé avec votre réponse, puis transcrit en texte.",
            "vWait": "Autorisez le micro pour commencer l'enregistrement.",
            "vRec": "Enregistrement en cours. Choisissez Arrêter l'enregistrement quand vous avez fini.",
            "vDone": "Message vocal enregistré, durée {time}. Vous pouvez l’écouter, recommencer ou l’envoyer.",
            "vMax": "Enregistrement arrêté à la limite de 2 minutes.", "vLeft": "encore {time}",
            "vShort": "C’était trop court. Réessayez.", "vGone": "Message vocal supprimé.",
            "vNone": "Micro indisponible : écrivez plutôt votre réponse.", "vFinish": "Arrêtez d'abord l'enregistrement.",
            "vBlockedApp": "L’accès au micro est désactivé pour cette app. Activez-le dans Réglages, ou écrivez votre réponse.",
        ],
        "de": [
            "next": "Weiter", "submit": "Senden", "close": "Schließen", "of": "von", "skip": "Überspringen", "type": "Ihre Antwort",
            "by": "Bereitgestellt von", "sent": "Ihr Feedback ist unterwegs.", "privacy": "Datenschutzhinweis", "yes": "Ja", "no": "Nein", "name": "Name", "email": "E-Mail", "phone": "Telefon", "stars": "Sterne",
            "vRecord": "Sprachnachricht aufnehmen", "vStop": "Aufnahme beenden", "vPlay": "Sprachnachricht abspielen", "vPause": "Pause",
            "vDelete": "Sprachnachricht löschen", "vAgain": "Neu aufnehmen", "vNote": "Sprachnachricht",
            "vConsent": "Ihre Sprachnachricht geht mit Ihrer Antwort an {org} und wird als Text abgeschrieben.", "vConsentAny": "Ihre Sprachnachricht wird mit Ihrer Antwort gesendet und als Text abgeschrieben.",
            "vWait": "Erlauben Sie das Mikrofon, um die Aufnahme zu starten.",
            "vRec": "Aufnahme läuft. Wählen Sie Aufnahme beenden, wenn Sie fertig sind.",
            "vDone": "Sprachnachricht aufgenommen, {time} lang. Sie können sie anhören, neu aufnehmen oder senden.",
            "vMax": "Aufnahme nach 2 Minuten beendet.", "vLeft": "noch {time}",
            "vShort": "Das war zu kurz. Bitte noch einmal.", "vGone": "Sprachnachricht gelöscht.",
            "vNone": "Mikrofon nicht verfügbar – bitte schreiben Sie Ihre Antwort.", "vFinish": "Beenden Sie zuerst die Aufnahme.",
            "vBlockedApp": "Der Mikrofonzugriff ist für diese App aus. Schalten Sie ihn in den Einstellungen ein oder schreiben Sie Ihre Antwort.",
        ],
        "es": [
            "next": "Siguiente", "submit": "Enviar", "close": "Cerrar", "of": "de", "skip": "Omitir", "type": "Tu respuesta",
            "by": "Con la tecnología de", "sent": "Tu opinión está en camino.", "privacy": "Aviso de privacidad", "yes": "Sí", "no": "No", "name": "Nombre", "email": "Correo", "phone": "Teléfono", "stars": "estrellas",
            "vRecord": "Grabar una nota de voz", "vStop": "Detener la grabación", "vPlay": "Escuchar la nota de voz", "vPause": "Pausar",
            "vDelete": "Eliminar la nota de voz", "vAgain": "Grabar de nuevo", "vNote": "Nota de voz",
            "vConsent": "Tu nota de voz se envía a {org} con tu respuesta y se transcribe a texto.", "vConsentAny": "Tu nota de voz se envía con tu respuesta y se transcribe a texto.",
            "vWait": "Permite el micrófono para empezar a grabar.", "vRec": "Grabando. Elige Detener la grabación cuando termines.",
            "vDone": "Nota de voz grabada, dura {time}. Puedes escucharla, grabar de nuevo o enviarla.",
            "vMax": "Grabación detenida al llegar a 2 minutos.", "vLeft": "quedan {time}",
            "vShort": "Fue demasiado corta. Inténtalo de nuevo.", "vGone": "Nota de voz eliminada.",
            "vNone": "Micrófono no disponible: escribe tu respuesta.", "vFinish": "Detén la grabación primero.",
            "vBlockedApp": "El acceso al micrófono está desactivado para esta app. Actívalo en Ajustes, o escribe tu respuesta.",
        ],
    ]

    /// The strings for a survey: its own wording (`ui`), else the built-in language, else English.
    public static func resolve(locale: String, overrides: [String: String] = [:]) -> [String: String] {
        let en = table["en"]!
        let lang = String(locale.prefix(2)).lowercased()
        let src = table[lang] ?? en
        var out: [String: String] = [:]
        for (k, v) in en { out[k] = overrides[k] ?? src[k] ?? v }
        // The line under a thank-you: nothing in a language we don't have, rather than English under it.
        if table[lang] == nil && overrides["sent"] == nil { out["sent"] = "" }
        return out
    }

    /// `{name}` placeholders.
    public static func fill(_ s: String, _ map: [String: String]) -> String {
        var out = s
        for (k, v) in map { out = out.replacingOccurrences(of: "{\(k)}", with: v) }
        return out
    }

    /// The answer box's placeholder. One that talks about voice is not used when no voice note can be left.
    public static func placeholder(_ own: String?, voice: Bool, fallback: String) -> String {
        guard let p = own, !p.isEmpty else { return fallback }
        let aboutVoice = p.range(of: "voice|vocal|sprach|voz", options: [.regularExpression, .caseInsensitive]) != nil
        return aboutVoice && !voice ? fallback : p
    }

    /// 0:12, 1:05
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// The text saved for an open question answered with a voice note. Fixed English on purpose: the app reads it.
    public static func voiceAnswer(typed: String, seconds: Double?) -> String {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let secs = seconds else { return String(t.prefix(5000)) }
        let label = "Voice note (" + clock(Double(max(1, Int(secs.rounded())))) + ")"
        return t.isEmpty ? label : String(t.prefix(4980)) + "\n\n" + label
    }
}
