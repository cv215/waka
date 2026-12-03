/// What the Google button says: the same Google sign-in behind each, only the words change with the screen.
enum GoogleWording {
  /// « S'inscrire avec Google », on the « Créer un compte » screen.
  signUp('S’inscrire avec Google'),

  /// « Se connecter avec Google », on the « J'ai déjà un compte » screen.
  signIn('Se connecter avec Google'),

  /// « Associer mon compte Google », from the account page.
  link('Associer mon compte Google');

  const GoogleWording(this.label);

  /// The words of the Android button; the website shows Google's own button with Google's matching words.
  final String label;
}
