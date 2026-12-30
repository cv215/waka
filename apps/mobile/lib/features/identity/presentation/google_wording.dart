import '../../../core/presentation/language_choice.dart';
/// What the Google button says: the same Google sign-in behind each, only the words change with the screen.
enum GoogleWording {
  /// « S'inscrire avec Google », on the « Créer un compte » screen.
  signUp,

  /// « Se connecter avec Google », on the « J'ai déjà un compte » screen.
  signIn,

  /// « Associer mon compte Google », from the account page.
  link;

  /// The words of the Android button; the website shows Google's own button with Google's matching words.
  String get label => switch (this) {
    GoogleWording.signUp => tr('S’inscrire avec Google'),
    GoogleWording.signIn => tr('Se connecter avec Google'),
    GoogleWording.link => tr('Associer mon compte Google'),
  };
}
