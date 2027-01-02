// The English version of every text of the app, keyed by its French text (founder, 7 December 2026). A French text
// missing here stays in French: test/language_test.dart fails for any tr('…') of lib/ without its English entry.
// `{name}` parts are kept as they are; the English sentence places them where English needs them.
const english = <String, String>{
  'Prochain virage': 'Next turn',
  'Départ près de {lieu}.': 'Pick up near {lieu}.',
  'Destination près de {lieu}.': 'Destination near {lieu}.',
  'Tourne à droite sur {rue}.': 'Turn right onto {rue}.',
  'Tourne à gauche sur {rue}.': 'Turn left onto {rue}.',
  'Tu roules sur {rue}.': 'You are on {rue}.',
  'Recentrer sur le départ': 'Re-centre on pickup',
  'Paiement dans l’appli': 'In-app payment',
  '1 personne': '1 person',
  '{n} personnes': '{n} people',
  '{n} places': '{n} seats',
  'Afficher les onglets': 'Show navigation tabs',
  'Masquer les onglets': 'Hide navigation tabs',
  'Recherche d’un chauffeur…': 'Looking for a driver…',
  'Recherche en cours sur ton compte': 'Search in progress on your account',
  'Les détails du trajet ne sont pas disponibles dans cet onglet.': 'Trip details are unavailable in this tab.',
  'Afficher la carte en 2D': 'Show 2D map',
  'Afficher la carte en 3D': 'Show 3D map',
  'Carte de jour': 'Day map',
  'Carte de nuit': 'Night map',
  'Activer les annonces de trajet': 'Turn on trip announcements',
  'Couper les annonces de trajet': 'Mute trip announcements',
  'Voir le trajet sur la carte': 'View trip on the map',
  'Suivre la voiture': 'Follow the car',
  // The number the team can call a person back on, and « chaque course commandée » (26 December 2026).
  'Ton numéro WhatsApp': 'Your WhatsApp number',
  'Numéro WhatsApp': 'WhatsApp number',
  'Numéro de téléphone': 'Phone number',
  'Pour te joindre si ton inscription est bloquée, si tu as besoin d’aide ou pour savoir si tu es bien arrivé après une course. Seule l’équipe Ouimoon peut le voir.':
      'So we can reach you if your sign-up is stuck, if you need help, or to know whether you arrived safely after a ride. Only the Ouimoon team can see it.',
  'J’utilise WhatsApp sur ce numéro': 'I use WhatsApp on this number',
  'Vérifie ce numéro. Au Cameroun : 9 chiffres, le premier est 6. Ailleurs : + puis l’indicatif du pays.':
      'Check this number. In Cameroon: 9 digits, starting with 6. Elsewhere: + then the country code.',
  'Merci, ton numéro est enregistré.': 'Thank you, your number is saved.',
  'Pas encore donné': 'Not given yet',
  '{number} (sans WhatsApp)': '{number} (no WhatsApp)',
  'Il manque ton numéro : l’équipe en a besoin pour te joindre au sujet de ton dossier. Rien n’est perdu.':
      'Your number is missing: the team needs it to reach you about your application. Nothing is lost.',
  'Donner mon numéro et envoyer': 'Give my number and send',
  'Me prévenir de chaque course commandée': 'Tell me about every ride ordered',
  'Une notification avec la ville, toutes les 10 minutes au plus.': 'A notification with the town, every 10 minutes at most.',
  // The driver's file in a few short steps (K94, 25 December 2026).
  '1 place': '1 seat',
  '4 chiffres, par exemple 2015.': '4 digits, for example 2015.',
  'Ajouter ce qui manque': 'Add what is missing',
  'Ajouter les autres pièces': 'Add the other items',
  'Après l’envoi : carte grise et attestation d’assurance en cours de validité.': 'After sending: registration document and valid insurance certificate.',
  'Après l’envoi : carte grise, assurance, visite technique, licence de transport de première catégorie et carte bleue du taxi.': 'After sending: registration document, insurance, roadworthiness certificate, first-category transport licence and the taxi’s blue card.',
  'Après l’envoi : l’arrière, les deux côtés, l’intérieur avant et l’intérieur arrière.': 'After sending: the back, both sides, the front seats and the back seats.',
  'Après l’envoi, quand tu veux': 'After sending, whenever you like',
  'Avant l’envoi : ta carte nationale d’identité ou ton passeport, et ton permis de conduire.': 'Before sending: your national identity card or passport, and your driving licence.',
  'Blanc': 'White',
  'Bleu': 'Blue',
  'Ce que tes clients verront.': 'What your passengers will see.',
  'Cette photo ne peut pas être changée maintenant : un agent la regarde, ou le dossier est fermé.': 'This photo cannot be changed now: an agent is looking at it, or the application is closed.',
  'Comme sur la plaque, par exemple CE 123 AB.': 'As on the plate, for example CE 123 AB.',
  'Commencer la correction': 'Start correcting',
  'Continuer mon dossier': 'Continue my application',
  'Continuer sans tout remplir': 'Continue without filling everything in',
  'Dernière vérification': 'Final check',
  'Détails de la voiture': 'Car details',
  'En entier et bien lisible.': 'The whole document, easy to read.',
  'En entier et bien lisible. Un passeport convient aussi.': 'The whole card, easy to read. A passport is fine too.',
  'Encore 1 étape': '1 step left',
  'Encore {v1} étapes': '{v1} steps left',
  'Gris': 'Grey',
  'Il manque : {v1}': 'Missing: {v1}',
  'Il reste une étape.': 'One step left.',
  'Il reste {v1} étapes.': '{v1} steps left.',
  'Jaune': 'Yellow',
  'Je l’enverrai plus tard': 'I will send it later',
  'Je n’en ai pas': 'I do not have one',
  'La galerie ne s’ouvre pas. Autorise-la dans les réglages du téléphone, ou prends la photo.': 'The gallery will not open. Allow it in your phone settings, or take the photo.',
  'La voiture en entier, de jour. La plaque doit se lire.': 'The whole car, in daylight. The plate must be readable.',
  'Le côté avec ta photo': 'The side with your photo',
  'Le nombre de places pour les clients, sans compter la tienne : 5 au maximum.': 'The number of seats for passengers, not counting yours: 5 at most.',
  'Le réseau a coupé. Ta photo est gardée ici : réessaie.': 'The connection dropped. Your photo is kept here: try again.',
  'Les autres photos et papiers se donnent après l’envoi, quand tu veux.': 'The other photos and documents come after sending, whenever you like.',
  'L’appareil photo ne s’ouvre pas. Autorise-le dans les réglages du téléphone, ou choisis une photo dans la galerie.': 'The camera will not open. Allow it in your phone settings, or choose a photo from the gallery.',
  'L’arrière, avec la plaque': 'The back, with the plate',
  'L’avant, avec la plaque': 'The front, with the plate',
  'Marque, modèle, couleur et plaque.': 'Make, model, colour and plate.',
  'Noir': 'Black',
  'Papiers de la voiture': 'Car documents',
  'Pas de réseau : ta voiture est gardée sur ce téléphone et partira toute seule. Continue.': 'No connection: your car is kept on this phone and will be sent by itself. Carry on.',
  'Pas de souci': 'No problem',
  'Pas envoyée': 'Not sent',
  'Ce que tu as envoyé suffit pour l’examen. Ajoute le reste quand tu veux depuis ton dossier.':
      'What you sent is enough for the review. Add the rest whenever you like from your file.',
  'Peu de choses avant l’envoi : ta voiture, une photo, ta carte d’identité et ton permis. Tu peux t’arrêter et reprendre plus tard.': 'Very little before sending: your car, one photo, your identity card and your licence. You can stop and carry on later.',
  'Photo de ta voiture': 'Photo of your car',
  'Photo suivante': 'Next photo',
  'Photographie ta voiture': 'Photograph your car',
  'Photos de ta voiture': 'Photos of your car',
  'Places pour les clients, sans compter la tienne': 'Seats for passengers, not counting yours',
  'Prendre la photo': 'Take the photo',
  'Prends de l’avance': 'Get ahead',
  'Presque fini': 'Almost done',
  'Quand tu veux : l’équipe regarde ce que tu ajoutes avec ton dossier.': 'Whenever you like: the team reviews what you add with your application.',
  'Quel chauffeur es-tu ?': 'What kind of driver are you?',
  'Quelle couleur ?': 'Which colour?',
  'Quelques minutes suffisent : prépare ta carte d’identité et ton permis.': 'It only takes a few minutes: have your identity card and licence ready.',
  'Quitter quand même': 'Leave anyway',
  'Remplis ce que tu sais. Ce qui est enregistré ne change plus.': 'Fill in what you know. What is saved can no longer be changed.',
  'Reprendre la photo': 'Retake the photo',
  'Reçu': 'Received',
  'Reçue': 'Received',
  'Rouge': 'Red',
  'Seuls ceux de ta situation sont demandés.': 'Only those for your situation are asked for.',
  'Si tu quittes maintenant, il faudra peut-être la reprendre. Quelques secondes suffisent.': 'If you leave now, you may have to take it again. It only needs a few seconds.',
  'Ta photo a été retrouvée : elle part maintenant.': 'Your photo was found: it is being sent now.',
  'Ta vidéo d’identité': 'Your identity video',
  'Ta voiture': 'Your car',
  'Terminé': 'Done',
  'Tes photos partent…': 'Sending your photos…',
  'Ton dossier peut partir quand même. L’équipe décidera si elle peut attendre cette pièce.': 'Your application can still be sent. The team will decide whether it can wait for this document.',
  'Ton permis de conduire': 'Your driving licence',
  'Touche une photo pour la prendre ou la choisir.': 'Tap a photo to take or choose it.',
  'Touche « Envoyer mon dossier ». Une photo ou une pièce manque ? Touche « Pas maintenant » : ton dossier part quand même.': 'Tap “Send my application”. A photo or document missing? Tap “Not now”: your application is sent all the same.',
  'Tout est prêt': 'Everything is ready',
  'Tout est prêt : il reste à l’envoyer.': 'Everything is ready: all that is left is to send it.',
  'Tu as dit que tu n’en as pas': 'You said you do not have one',
  'Tu l’enverras plus tard': 'You will send it later',
  'Un dernier coup d’œil, puis envoie ton dossier.': 'One last look, then send your application.',
  'Une correction est demandée': 'A correction is needed',
  'Une photo est encore en cours d’envoi': 'A photo is still being sent',
  'Une seule photo pour envoyer ton dossier : l’avant, en entier, avec la plaque lisible, de préférence en plein jour.': 'A single photo to send your application: the front, whole car, with a readable plate, preferably in daylight.',
  'Vert': 'Green',
  'particulier': 'private',
  'taxi': 'taxi',
  '{v1} papiers': '{v1} documents',
  '{v1} photos': '{v1} photos',
  '{v1} places': '{v1} seats',
  'À faire': 'To do',
  'Pas encore lu': 'Not read yet',
  'Tes places pour les passagers passent de {seats} à {v1} : la capacité compte le chauffeur.':
      'Your passenger seats go from {seats} to {v1}: the capacity includes the driver.',
  'Écris-le avec des lettres et des chiffres, 40 caractères au plus.': 'Use letters and digits, 40 characters at most.',
  'Galerie': 'Gallery',
  'À photographier': 'To photograph',
  'Écris d’abord l’immatriculation de ta voiture : cette pièce s’y rattache.': 'First enter your car’s registration number: this document is linked to it.',
  'Étape {v1} sur {v2}': 'Step {v1} of {v2}',
  // « Comment as-tu connu Ouimoon ? » and the prospector's code (24 December 2026, 1 January 2027).
  'Dans sa liste, cette personne verra ton nom raccourci (comme « Serge N. »), la date de ton inscription et où tu en es : première course faite, dossier chauffeur envoyé ou validé. Jamais ton numéro, tes papiers ni tes trajets.':
      'In their list, this person will see your short name (like “Serge N.”), the date you signed up and where you are: first ride taken, driver file sent or approved. Never your number, your documents or your trips.',
  'Ce code prend la place de celui d’un parrain : tu n’auras pas de parrain, ni la réduction de son code.':
      'This code takes the place of a referrer’s: you will have no referrer, nor the discount of their code.',
  'Ce code prend la place de celui d’un parrain : tu n’auras pas de parrain.':
      'This code takes the place of a referrer’s: you will have no referrer.',
  'C’est ton propre code : il sert à inscrire d’autres personnes.':
      'This is your own code: it is for signing up other people.',
  'Trop tard : ce code s’ajoute avant ta première course, ton premier voyage ou l’envoi d’un dossier chauffeur.':
      'Too late: this code is added before your first ride, your first trip or the sending of a driver file.',
  'Ton code de prospecteur remplace ton code de parrainage': 'Your agent code replaces your referral code',
  'Pendant une pause, cette page est fermée : elle se rouvre à ton retour, avec tes inscrits.':
      'During a break, this page is closed: it opens again when you are back, with the people you signed up.',
  'Tant que tu es prospecteur, ton code de parrainage ne prend plus personne. Ton code de prospecteur et tes inscrits sont dans l’administration Ouimoon, page « Mes inscrits ».':
      'While you are an agent, your referral code takes nobody new. Your agent code and the people you signed up are in the Ouimoon administration, page “Mes inscrits”.',
  'Si tu avais déjà des filleuls, ils restent, avec leurs bonus.': 'If you had already referred people, they stay, with their bonuses.',
  'Tes anciens filleuls restent, avec leurs bonus.': 'The people you already referred stay, with their bonuses.',
  'Tu t’es inscrit avec {name}, prospecteur Ouimoon : tu n’as pas de parrain.':
      'You signed up with {name}, an Ouimoon agent: you have no referrer.',
  'C’est bien ton prospecteur ?':
      'Is this your Ouimoon agent?',
  'Une fois enregistré, il ne peut plus être changé.':
      'Once saved, it cannot be changed.',
  'Non, corriger':
      'No, correct it',
  'Oui, enregistrer':
      'Yes, save',
  'Un parrain ou un prospecteur est déjà enregistré pour ton compte. Il ne peut plus changer.':
      'A referrer or an agent is already saved for your account. It can no longer change.',
  'Trop tard : ce code s’ajoute avant l’envoi du dossier chauffeur.':
      'Too late: this code is added before the driver file is sent.',
  'Le code d’un prospecteur compte 6 caractères (lettres et chiffres). Efface-le si tu n’en as pas.':
      'An agent’s code has 6 characters (letters and digits). Clear it if you do not have one.',
  'Inscrit avec {name}':
      'Signed up with {name}',
  'Un prospecteur Ouimoon t’a aidé ?':
      'Did an Ouimoon agent help you?',
  'Code de ton prospecteur':
      'Your agent’s code',
  'Facultatif. Il ne pourra plus être ajouté après l’envoi.':
      'Optional. It can no longer be added after sending.',
  'Pour envoyer sans code, vide la case.':
      'To send without a code, clear the box.',
  'Enregistrer ce code':
      'Save this code',
  'Comment as-tu connu Ouimoon ?':
      'How did you hear about Ouimoon?',
  'Un prospecteur Ouimoon':
      'An Ouimoon agent',
  'Un proche':
      'A friend or relative',
  'Un chauffeur Ouimoon':
      'An Ouimoon driver',
  'Un flyer ou une affiche':
      'A flyer or a poster',
  'Les réseaux sociaux':
      'Social media',
  'Une recherche internet':
      'An internet search',
  'Un code compte 6 ou 8 caractères (lettres et chiffres, sans 0, O, 1 ni I).':
      'A code has 6 or 8 characters (letters and digits, without 0, O, 1 or I).',
  'Choisis une réponse, ou touche « Passer ».':
      'Choose an answer, or tap “Skip”.',
  'On t’a donné un code ?':
      'Were you given a code?',
  'Le code reçu': 'The code you were given',
  'Celui de ton parrain ou d’un prospecteur Ouimoon. Ce choix est définitif.':
      'From your referrer or an Ouimoon agent. This choice is final.',
  'Passer':
      'Skip',
  // The sponsor's code, at the sign-up, at the first ride and in its own tab (30 December 2026).
  'Tu as un code de parrainage ?': 'Do you have a referral code?',
  'Mets-le avant ta première course ou ton premier voyage : après, il ne peut plus être ajouté.':
      'Enter it before your first ride or first trip: after that, it can no longer be added.',
  'Mets-le avant ta première course ou ton premier voyage : après, le code d’un parrain ne peut plus être ajouté.':
      'Enter it before your first ride or trip: after that, a referrer’s code can no longer be added.',
  'On te le redemande à ta première course.': 'We will ask you again at your first ride.',
  'On ne te le demandera plus.': 'We will not ask you again.',
  'Tu le mettras toi-même dans Compte.': 'You will enter it yourself in Account.',
  'Ta commande continue juste après.': 'Your order goes on right after.',
  'Ta réservation continue juste après.': 'Your booking goes on right after.',
  'Tu passes en ligne juste après.': 'You go online right after.',
  'Tu publies ton voyage juste après.': 'You publish your trip right after.',
  'Je n’ai pas de code': 'I don’t have a code',
  'Tu as une minute ? C’est le moment : dès que ta première course est payée, le code ne peut plus être ajouté.':
      'Do you have a minute? Now is the time: once your first ride is paid, the code can no longer be added.',
  'Tu as une minute ? C’est le moment : dès que ton premier voyage est payé, le code ne peut plus être ajouté.':
      'Do you have a minute? Now is the time: once your first trip is paid, the code can no longer be added.',
  'Enregistrer et continuer': 'Save and continue',
  'Quelqu’un t’a fait découvrir Ouimoon ? Mets son code ici. Cette personne reçoit un bonus sur tes courses, et toi, tu ne paies rien de plus.':
      'Did someone tell you about Ouimoon? Enter their code here. They get a bonus on your rides, and you pay nothing more.',
  'Quelqu’un t’a fait découvrir Ouimoon ? Mets son code ici. Cette personne reçoit un bonus sur tes courses, et toi, tu paies moins.':
      'Did someone tell you about Ouimoon? Enter their code here. They get a bonus on your rides, and you pay less.',
  '{amount} de moins sur ta première course en ville': '{amount} off your first ride in town',
  '{amount} de moins sur tes {rides} premières courses en ville': '{amount} off each of your first {rides} rides in town',
  'En ce moment, qui s’inscrit avec ton code paie {amount} de moins sur sa première course en ville.':
      'Right now, whoever signs up with your code gets {amount} off their first ride in town.',
  'En ce moment, qui s’inscrit avec ton code paie {amount} de moins sur ses {rides} premières courses en ville.':
      'Right now, whoever signs up with your code gets {amount} off each of their first {rides} rides in town.',
  'Offre limitée, jusqu’au {day} au plus tard.': 'Limited offer, until {day} at the latest.',
  'Leur réduction est limitée : jusqu’au {day} au plus tard.': 'Their discount is limited: until {day} at the latest.',
  'Sur ta prochaine course en ville': 'On your next ride in town',
  'Sur tes {ridesLeft} prochaines courses en ville': 'On your next {ridesLeft} rides in town',
  'Celui de ton parrain ou d’un prospecteur Ouimoon. Seul celui d’un parrain donne la réduction. Ce choix est définitif.':
      'From your referrer or an Ouimoon agent. Only a referrer’s code gives the discount. This choice is final.',
  'Tu paies {advantage}.': 'You get {advantage}.',
  'Avec un code de parrain : {advantage}.': 'With a referrer’s code: {advantage}.',
  'À ton tour': 'Your turn',
  'Partage ton lien et gagne un bonus sur chaque course en ville de tes proches, pendant 12 mois. Eux paient {amount} de moins sur leur première course en ville.':
      'Share your link and earn a bonus on every ride in town your friends take, for 12 months. They get {amount} off their first ride in town.',
  'Partage ton lien et gagne un bonus sur chaque course en ville de tes proches, pendant 12 mois. Eux paient {amount} de moins sur leurs {rides} premières courses en ville.':
      'Share your link and earn a bonus on every ride in town your friends take, for 12 months. They get {amount} off each of their first {rides} rides in town.',
  'WhatsApp n’a pas pu s’ouvrir. Ton lien est dans Compte, Parrainage.': 'WhatsApp could not open. Your link is in Account, Referrals.',
  'À faire avant ta première course ou ton premier voyage : après, le code ne peut plus être ajouté.':
      'To do before your first ride or trip: after that, the code can no longer be added.',
  'À mettre avant ta première course ou ton premier voyage': 'To enter before your first ride or trip',
  'Comment ça marche, en vidéo': 'How it works, on video (in French)',
  'Où mettre le code de mon parrain ?': 'Where do I enter my referrer’s code?',
  'Dans Compte, touche « Code de mon parrain », avant ta première course ou ton premier voyage. Une fois le code enregistré, ou la première course ou le premier voyage payé, cette ligne disparaît : le parrain ne peut plus être ajouté ni changé.':
      'In Account, tap “My referrer’s code” before your first ride or trip. Once the code is saved, or the first ride or trip is paid, this line disappears: the referrer can no longer be added or changed.',
  'Mettre le code de mon parrain': 'Enter my referrer’s code',
  'Le parrain se choisit avant ta première course ou ton premier voyage : il ne peut plus être ajouté.':
      'A referrer is chosen before your first ride or trip: it can no longer be added.',
  'Dis-le à tes proches : ton code se met avant leur première course ou leur premier voyage. Après, il est trop tard.':
      'Tell your friends: your code goes in before their first ride or trip. After that, it is too late.',
  'Rejoins Ouimoon avec mon code de parrainage : {code}. Mets-le avant ta première course ou ton premier voyage, après ce n’est plus possible.':
      'Join Ouimoon with my referral code: {code}. Enter it before your first ride or trip, after that it is no longer possible.',
  // The time left before the taxi and before the destination, and the arrival ringtone (15 December 2026).
  'Ton chauffeur arrive dans {n}\u00a0min': 'Your driver is coming in {n}\u00a0min',
  'Ton chauffeur arrive dans moins d’une minute': 'Your driver is coming in less than a minute',
  'Arrivée dans {n} min': 'Arriving in {n} min',
  'Arrivée dans moins d’une minute': 'Arriving in less than a minute',
  'Sonnerie d’arrivée du taxi': 'Taxi arrival ringtone',
  'Elle sonne deux minutes avant ton chauffeur, puis quand il est là, et à la fin tant que tu ne dis pas si tu es bien arrivé, si l’application est ouverte. Touche une sonnerie pour l’écouter et la choisir.':
      'It rings two minutes before your driver, then when he is there, and at the end until you say whether you have arrived, if the app is open. Tap a ringtone to hear it and choose it.',
  'Clochette': 'Little bell',
  'Carillon': 'Chimes',
  'Bip bip': 'Beep beep',
  'Marimba': 'Marimba',
  'Klaxon doux': 'Soft horn',
  'Nouvelle course : tu gagnes {driverXaf} francs.': 'New ride: you earn {driverXaf} francs.',
  'Nouvelle course sur ton chemin : tu gagnes {driverXaf} francs.': 'New ride on your way: you earn {driverXaf} francs.',
  'Tu es en ligne': 'You are online',
  'Arrêter la sonnerie': 'Stop the ringing',
  'Ouimoon garde ta position pour te proposer des courses, même téléphone verrouillé.':
      'Ouimoon keeps your position to offer you rides, even with the phone locked.',
  'Nouvelle course à {n} min': 'New ride {n} min away',
  // Welcome and account opening.
  'Choisis un mot de passe d’au moins 10 caractères, différent de ton adresse et pas trop courant.':
      'Choose a password of at least 10 characters, different from your address and not too common.',
  'Adresse ou mot de passe incorrect. Relis chaque lettre : une majuscule et une minuscule comptent comme différentes.':
      'Wrong address or password. Check each letter: a capital and a small letter are not the same.',
  'Code incorrect ou expiré.': 'Wrong or expired code.',
  'Cette adresse a déjà un compte. Connecte-toi, ou choisis « Mot de passe oublié ».':
      'This address already has an account. Sign in, or choose “Forgot password”.',
  'Trop d’essais. Réessaie dans 15 minutes.': 'Too many attempts. Try again in 15 minutes.',
  'L’envoi des e-mails n’est pas encore ouvert. Utilise Google pour l’instant.':
      'E-mails cannot be sent yet. Use Google for now.',
  'Vérifie ce que tu as saisi.': 'Check what you typed.',
  'Service indisponible. Réessaie plus tard.': 'Service unavailable. Try again later.',
  'Pas de réponse. Réessaie.': 'No answer. Try again.',
  'Réponse illisible. Réessaie.': 'Unreadable answer. Try again.',
  'Stockage du téléphone indisponible. Réessaie.': 'Phone storage unavailable. Try again.',
  'Ce compte a déjà ce moyen de connexion.': 'This account already has this sign-in method.',
  'Google n’a pas confirmé la connexion. Réessaie.': 'Google did not confirm the sign-in. Try again.',
  'Connexion avec Google indisponible pour le moment. Utilise ton adresse e-mail.':
      'Google sign-in is unavailable for now. Use your e-mail address.',
  'Connexion avec Google impossible pour le moment. Réessaie.': 'Google sign-in is not possible right now. Try again.',
  'Vérifie ton adresse e-mail, par exemple paul.etoa@gmail.com.': 'Check your e-mail address, for example paul.etoa@gmail.com.',
  'Saisis ton mot de passe.': 'Enter your password.',
  'Saisis les 6 chiffres du code.': 'Enter the 6 digits of the code.',
  'Ton prénom et ton nom.': 'Your first and last name.',
  'Ce nom ne peut pas être utilisé.': 'This name cannot be used.',
  'Le nom n’a pas été enregistré. Réessaie.': 'The name was not saved. Try again.',
  'Démarrage impossible': 'Cannot start',
  'Réessayer': 'Try again',
  'Bienvenue sur {app}': 'Welcome to {app}',
  'Conduis en ville et publie tes voyages, avec ton compte Ouimoon.':
      'Drive in town and publish your trips, with your Ouimoon account.',
  'Tes courses en ville et tes voyages au Cameroun.': 'Your rides in town and your trips across Cameroon.',
  'Créer un compte': 'Create an account',
  'J’ai déjà un compte': 'I already have an account',
  'Voir le prix d’une course': 'See the price of a ride',
  'ou': 'or',
  'Crée ton compte': 'Create your account',
  'Avec ton adresse e-mail ou ton compte Google.': 'With your e-mail address or your Google account.',
  'De {min} à {max} caractères': '{min} to {max} characters',
  '{max} caractères au maximum': '{max} characters at most',
  'Maximum atteint : {max} caractères': 'Limit reached: {max} characters',
  'Encore 1 caractère': '1 more character',
  'Encore {n} caractères': '{n} more characters',
  'Attention, espace au début': 'Careful, space at the start',
  'Attention, espace à la fin': 'Careful, space at the end',
  'Aucune majuscule': 'No capital letter',
  'Tout est en majuscules': 'All in capitals',
  'Majuscule : 1er caractère': 'Capital letter: character 1',
  'Majuscule : {n}e caractère': 'Capital letter: character {n}',
  'Majuscules : caractères {list}': 'Capital letters: characters {list}',
  '{n} majuscules': '{n} capital letters',
  'Créer mon compte': 'Create my account',
  'Me connecter avec cette adresse': 'Sign in with this address',
  'Déjà un compte ? Se connecter': 'Already have an account? Sign in',
  'Entre le code envoyé à {address}': 'Enter the code sent to {address}',
  'Il est valable 15 minutes. Pense à regarder dans les courriers indésirables.':
      'It is valid for 15 minutes. Remember to check your spam folder.',
  'Se connecter': 'Sign in',
  'Connecte-toi': 'Sign in',
  'Avec l’adresse e-mail ou le compte Google de ton compte Ouimoon.':
      'With the e-mail address or the Google account of your Ouimoon account.',
  'Mot de passe oublié ?': 'Forgot password?',
  'Pas encore de compte ? Créer un compte': 'No account yet? Create one',
  'Mot de passe oublié': 'Forgot password',
  'Entre l’adresse de ton compte : un code à 6 chiffres va t’y être envoyé.':
      'Enter your account’s address: a 6-digit code will be sent to it.',
  'Recevoir un code': 'Get a code',
  'Puis choisis ton nouveau mot de passe. Le code est valable 15 minutes.':
      'Then choose your new password. The code is valid for 15 minutes.',
  'Code à 6 chiffres': '6-digit code',
  'Nouveau mot de passe': 'New password',
  'Changer le mot de passe': 'Change the password',
  'Ton nom complet': 'Your full name',
  'Ce compte est nouveau : il lui faut ton nom.': 'This account is new: it needs your name.',
  'Prénom Nom': 'First Last',
  'C’est parti': 'Let’s go',
  'Retour': 'Back',

  // Account > Language.
  'Langue': 'Language',
  'Crédits des images': 'Image credits',
  // Every other screen of both apps.
  'Ça prend un peu de temps : Ouimoon attend la réponse du serveur. Garde l’app ouverte, rien ne sera fait en double.':
      'This is taking a moment: Ouimoon is waiting for the server. Keep the app open, nothing will be done twice.',
  'Chargement':
      'Loading',
  'Aucun dossier chauffeur pour ce compte.':
      'No driver application for this account.',
  'Ton dossier n’est pas encore approuvé.':
      'Your application is not approved yet.',
  'Une pièce essentielle a expiré : renouvelle-la pour recevoir de nouvelles réservations.':
      'A key document has expired: renew it to receive new bookings.',
  'Une pièce essentielle n’est plus valable : remplace-la.':
      'A key document is no longer valid: replace it.',
  'Une exigence de ton dossier est en cours de confirmation par Ouimoon.':
      'A requirement of your application is being confirmed by Ouimoon.',
  'Abonnement 30 jours':
      '30-day subscription',
  'Abonnement payé : 30 jours, qui commencent après ton essai ou ta période en cours.':
      'Subscription paid: 30 days, starting after your trial or your current period.',
  'Accès actif':
      'Access active',
  'Ton abonnement est en cours.':
      'Your subscription is running.',
  'En taxi, aucun abonnement n’est demandé.':
      'As a taxi, no subscription is needed.',
  'Abonnement nécessaire':
      'Subscription needed',
  'Les voyages entre villes restent possibles sans abonnement.':
      'Trips between cities remain possible without a subscription.',
  'Accès provisoire':
      'Temporary access',
  'Nouvelles réservations bloquées':
      'New bookings blocked',
  'Les courses déjà acceptées restent suivies par l’assistance Ouimoon.':
      'Rides already accepted are still followed by Ouimoon support.',
  'Pas encore d’accès chauffeur':
      'No driver access yet',
  'L’accès s’ouvre après l’approbation de ton dossier.':
      'Access opens once your application is approved.',
  'En cours':
      'In progress',
  'Mon accès chauffeur':
      'My driver access',
  'Actualiser':
      'Refresh',
  'La session est refusée. Reconnecte-toi.':
      'The session was refused. Sign in again.',
  'Ce service est momentanément indisponible. Réessaie plus tard.':
      'This service is temporarily unavailable. Try again later.',
  'La réponse n’est pas arrivée. Actualise.':
      'The answer did not arrive. Refresh.',
  'La réponse n’a pas pu être vérifiée. Actualise.':
      'The answer could not be checked. Refresh.',
  'État':
      'Status',
  'Étapes':
      'Steps',
  'Dossier approuvé':
      'Application approved',
  'Première course payée et terminée':
      'First ride paid and finished',
  'À renouveler dans « Mes pièces » : {length} pièce(s).':
      'To renew in “My documents”: {length} document(s).',
  'Date de fin de validité (Annuler s’il n’y en a pas)':
      'Expiry date (Cancel if there is none)',
  'Ce dossier n’est pas accessible.':
      'This application is not accessible.',
  'Cette photo a été refusée : utilise une photo JPEG ou PNG nette, d’au moins 320 × 240 pixels.':
      'This photo was refused: use a sharp JPEG or PNG photo of at least 320 × 240 pixels.',
  'Cette demande ne correspond plus au serveur. Choisis la photo à nouveau.':
      'This request no longer matches the server. Choose the photo again.',
  'La photo dépasse 10 Mo. Choisis une photo plus légère.':
      'The photo is larger than 10 MB. Choose a lighter photo.',
  'Format non accepté : seules les photos JPEG ou PNG sont possibles.':
      'Format not accepted: only JPEG or PNG photos are possible.',
  'L’envoi des photos est momentanément indisponible. Réessaie plus tard.':
      'Sending photos is temporarily unavailable. Try again later.',
  'La réponse n’est pas arrivée. Réessaie le même envoi pour connaître son résultat.':
      'The answer did not arrive. Try the same upload again to know its result.',
  'La réponse n’a pas pu être vérifiée. Réessaie ou relis l’état des photos.':
      'The answer could not be checked. Try again or reload the photos’ status.',
  'Cette action n’est pas possible maintenant.':
      'This action is not possible now.',
  'Cette pièce n’est pas demandée pour ta situation.':
      'This document is not required for your situation.',
  'Renseigne d’abord l’immatriculation du véhicule.':
      'First enter the vehicle’s registration number.',
  'La date de fin de validité est déjà passée : il faut une pièce en cours de validité.':
      'The expiry date has already passed: you need a valid document.',
  'Envoi en cours…':
      'Sending…',
  'Réessayer l’envoi':
      'Try the upload again',
  'Prendre une photo':
      'Take a photo',
  'Choisir dans la galerie':
      'Choose from the gallery',
  'L’année s’écrit en 4 chiffres, entre 1900 et {v1} (par exemple 2015).':
      'The year has 4 digits, between 1900 and {v1} (for example 2015).',
  'Nombre de personnes autorisées, chauffeur compris : entre 2 et 99 (souvent 5 pour une berline).':
      'Number of people allowed, driver included: between 2 and 99 (often 5 for a saloon car).',
  'Au plus {v1} : la capacité de {total} compte déjà le chauffeur.':
      'At most {v1}: the capacity of {total} already counts the driver.',
  'Lettres et chiffres, avec espaces ou tirets au milieu, au moins 2 caractères (par exemple CE 123 AB).':
      'Letters and digits, with spaces or hyphens in between, at least 2 characters (for example CE 123 AB).',
  'La session est refusée. Les informations locales de connexion ont été effacées.':
      'The session was refused. The sign-in data on this phone has been erased.',
  'Le dossier a changé depuis sa lecture. Il a été relu ; vérifie-le avant de modifier.':
      'The application changed since it was read. It has been reloaded; check it before changing it.',
  'La demande enregistrée ne correspond plus au serveur. Le dossier a été relu.':
      'The saved request no longer matches the server. The application has been reloaded.',
  'La reprise de cette demande a expiré. Le dossier a été relu ; vérifie son état.':
      'Resuming this request has expired. The application has been reloaded; check its status.',
  'Un dossier est déjà ouvert pour ce compte. Il a été relu.':
      'An application is already open for this account. It has been reloaded.',
  'Ce dossier n’est pas accessible. L’état actuel a été relu.':
      'This application is not accessible. Its current status has been reloaded.',
  'La réponse est incertaine. Reprends la même demande pour retrouver son résultat.':
      'The answer is uncertain. Resume the same request to find its result.',
  'La réponse n’a pas pu être vérifiée. Reprends la demande ou relis le dossier.':
      'The answer could not be checked. Resume the request or reload the application.',
  'Le stockage protégé n’a pas accepté la demande. Rien n’a été envoyé.':
      'The protected storage did not accept the request. Nothing was sent.',
  'Vérifie les informations : années, capacité et places, immatriculation (lettres, chiffres, espace ou tiret).':
      'Check the details: years, capacity and seats, registration number (letters, digits, space or hyphen).',
  'Le serveur a refusé ces informations sans les enregistrer. Le dossier a été relu.':
      'The server refused these details without saving them. The application has been reloaded.',
  'Le dossier n’a pas pu partir. Relis-le puis appuie de nouveau sur « Envoyer mon dossier ».':
      'The application could not be sent. Reload it, then press “Send my application” again.',
  'Le dossier est en cours d’examen ou fermé : il ne peut pas être modifié maintenant.':
      'The application is being reviewed or is closed: it cannot be changed now.',
  'Tous les champs du véhicule sont vides : rien n’a été envoyé, ton véhicule déjà enregistré est gardé. Remplis-les pour le modifier.':
      'All the vehicle fields are empty: nothing was sent, your saved vehicle is kept. Fill them in to change it.',
  'L’immatriculation déjà enregistrée ne peut pas être effacée, seulement corrigée. Ton véhicule n’a pas été modifié.':
      'The saved registration number cannot be erased, only corrected. Your vehicle was not changed.',
  'Candidature chauffeur':
      'Driver application',
  'Reprendre la demande':
      'Resume the request',
  'Relire mon dossier':
      'Reload my application',
  'Commencer un dossier taxi':
      'Start a taxi application',
  'Commencer un dossier particulier':
      'Start a private driver application',
  'Marque':
      'Make',
  'Modèle':
      'Model',
  'Année':
      'Year',
  'Couleur':
      'Colour',
  'Immatriculation':
      'Registration number',
  'Capacité totale autorisée':
      'Total authorised capacity',
  'Places passagers proposées':
      'Passenger seats offered',
  'Droit d’utiliser le véhicule':
      'Right to use the vehicle',
  'Vidéo avec ta carte d’identité':
      'Video with your ID card',
  'Envoyer mon dossier':
      'Send my application',
  'Dossier envoyé':
      'Application sent',
  'Dossier refusé':
      'Application refused',
  'Dossier remplacé':
      'Application replaced',
  'Merci, ton dossier est bien envoyé. L’équipe Ouimoon va l’étudier et te recontactera.':
      'Thank you, your application has been sent. The Ouimoon team will review it and contact you.',
  'Complète ta voiture': 'Complete your car',
  'Sans ton nombre de places, aucune demande ne peut t’arriver.': 'Without your number of seats, no request can reach you.',
  'Quelques informations manquent encore.': 'A few details are still missing.',
  'Sans ton nombre de places, aucune demande ne peut t’arriver. Remplis ce qui manque ; ce qui est déjà enregistré ne change plus.':
      'Without your number of seats, no request can reach you. Fill in what is missing; what is already saved no longer changes.',
  'Remplis ce qui manque ; ce qui est déjà enregistré ne change plus.':
      'Fill in what is missing; what is already saved no longer changes.',
  'Enregistrer ma voiture': 'Save my car',
  'Tu peux passer en mode chauffeur. L’accès dépend aussi de la validité de tes pièces et, pour un particulier, de l’abonnement.':
      'You can switch to driver mode. Access also depends on the validity of your documents and, for a private driver, on the subscription.',
  'Dernière décision':
      'Latest decision',
  'Nombre de personnes inscrit sur la carte grise, chauffeur compris : de 2 à 99.':
      'Number of people written on the registration card, driver included: 2 to 99.',
  'Titulaire : la carte grise est à ton nom. Sinon, le titulaire t’autorise à l’utiliser.':
      'Owner: the registration card is in your name. Otherwise, the owner allows you to use it.',
  'Je suis titulaire':
      'I am the owner',
  'J’ai un droit d’utilisation':
      'I have a right of use',
  'correction demandée':
      'correction requested',
  'Acceptée':
      'Accepted',
  'Cette image a été refusée : photographie le document en entier, net et lisible (JPEG ou PNG).':
      'This image was refused: photograph the whole document, sharp and readable (JPEG or PNG).',
  'L’image dépasse 10 Mo. Choisis une image plus légère.':
      'The image is larger than 10 MB. Choose a lighter image.',
  'Format non accepté : seules les images JPEG ou PNG sont possibles.':
      'Format not accepted: only JPEG or PNG images are possible.',
  'Vérifiée par l’équipe.':
      'Checked by the team.',
  'Envoyée. L’équipe va la regarder.':
      'Sent. The team will watch it.',
  'Filme-toi en tenant ta carte nationale d’identité, bien lisible (4 à 20 secondes).':
      'Film yourself holding your national ID card, clearly readable (4 to 20 seconds).',
  'Faire la vidéo':
      'Record the video',
  'Refaire la vidéo':
      'Record the video again',
  'Photographier':
      'Photograph',
  'Choisir une image':
      'Choose an image',
  'Guide du chauffeur':
      'Driver’s guide',
  'De l’inscription à ta première course':
      'From sign-up to your first ride',
  'Toutes les étapes, dans l’ordre. Touche une étape pour la lire.':
      'Every step, in order. Tap a step to read it.',
  'Ouimoon roule dans toutes les villes du Cameroun. Les voyages relient les villes entre elles.':
      'Ouimoon runs in every city of Cameroon. Trips connect the cities with each other.',
  'Avant de conduire':
      'Before you drive',
  'Ouvre Ouimoon Chauffeur et touche « Créer un compte », avec ton adresse e-mail ou ton compte Google.':
      'Open Ouimoon Chauffeur and tap “Create an account”, with your e-mail address or your Google account.',
  'Avec ton adresse e-mail, ton compte s’ouvre tout de suite, sans code. Mot de passe oublié : « Mot de passe oublié ? » t’envoie un code par e-mail.':
      'With your e-mail address, your account opens at once, without a code. Forgot your password: “Forgot password?” sends you a code by e-mail.',
  'Choisis un mot de passe d’au moins 10 caractères, puis écris ton prénom et ton nom. Tes clients ne voient que ton prénom.':
      'Choose a password of at least 10 characters, then write your first and last name. Your clients only see your first name.',
  'Le même compte marche aussi dans l’application Ouimoon, pour commander une course.':
      'The same account also works in the Ouimoon app, to order a ride.',
  'Choisis Taxi ou Particulier':
      'Choose Taxi or Private driver',
  'Va dans Compte, puis « Devenir chauffeur ». Un seul profil à la fois.':
      'Go to Account, then “Become a driver”. One profile at a time.',
  'Taxi : sans abonnement.':
      'Taxi: no subscription.',
  'Particulier : un essai gratuit, puis 3 000 F pour 30 jours (voir l’étape « Ton accès de particulier »).':
      'Private driver: a free trial, then 3,000 F for 30 days (see the step “Your access as a private driver”).',
  'Plus tard, tu peux changer de situation sans nouveau compte. Ton profil actuel reste actif pendant l’examen du nouveau dossier.':
      'Later, you can change your situation without a new account. Your current profile stays active while the new application is reviewed.',
  'Décris ton véhicule':
      'Describe your vehicle',
  'Indique la marque, le modèle, l’année, la couleur et l’immatriculation.':
      'Enter the make, the model, the year, the colour and the registration number.',
  'Indique la capacité totale autorisée (chauffeur compris) et les places passagers proposées : 5 au maximum.':
      'Enter the total authorised capacity (driver included) and the passenger seats offered: 5 at most.',
  'Ajoute tes pièces':
      'Add your documents',
  'Pour tous : carte nationale d’identité ou passeport, permis de conduire de la catégorie du véhicule, carte grise et attestation d’assurance en cours de validité.':
      'For everyone: national ID card or passport, driving licence for the vehicle’s category, registration card and valid insurance certificate.',
  'Pour un taxi, en plus : certificat de visite technique, licence de transport de première catégorie et carte bleue du taxi.':
      'For a taxi, also: roadworthiness certificate, first-category transport licence and the taxi’s blue card.',
  'Si le véhicule n’est pas à ton nom : l’autorisation écrite et signée du propriétaire.':
      'If the vehicle is not in your name: the owner’s written and signed authorisation.',
  'Touche « Photographier » ou « Choisir une image », puis indique la date de fin de validité si la pièce en a une.':
      'Tap “Photograph” or “Choose an image”, then enter the expiry date if the document has one.',
  'Une pièce déjà acceptée et encore valable est reprise : tu n’as pas à la renvoyer.':
      'A document already accepted and still valid is reused: you don’t have to send it again.',
  'Fais ta vidéo d’identité':
      'Record your identity video',
  'Entre 4 et 20 secondes : ton visage dans le cadre du haut, le recto de ta carte d’identité dans le cadre du bas.':
      'Between 4 and 20 seconds: your face in the top frame, the front of your ID card in the bottom frame.',
  'Mets-toi dans un endroit bien éclairé, sans lunettes de soleil ni casquette. Le son n’est pas enregistré.':
      'Stand in a well-lit place, without sunglasses or a cap. Sound is not recorded.',
  'La vidéo est gardée chiffrée et effacée 30 jours après la décision.':
      'The video is kept encrypted and erased 30 days after the decision.',
  'Envoie ton dossier':
      'Send your application',
  'À la dernière étape, touche « Envoyer mon dossier ».':
      'At the last step, tap “Send my application”.',
  'Il te manque une photo ou une pièce ? Ce n’est pas grave : pour chacune, choisis « Je ne l’ai pas » ou « Je ne peux pas maintenant ». L’agent le verra en examinant ton dossier.':
      'Missing a photo or a document? That’s fine: for each one, choose “I don’t have it” or “I can’t now”. The agent will see it when reviewing your application.',
  'Un agent l’examine. S’il demande une correction, le motif s’affiche : corrige, puis renvoie.':
      'An agent reviews it. If a correction is requested, the reason is shown: correct it, then send it again.',
  'Une fois ton dossier approuvé, Compte affiche « Mon profil chauffeur ».':
      'Once your application is approved, Account shows “My driver profile”.',
  'Conduire en ville':
      'Driving in town',
  'Autorise ta position':
      'Allow your location',
  'Ta position est obligatoire pour conduire : elle sert à te proposer les clients proches et à les guider jusqu’à toi.':
      'Your location is required to drive: it is used to offer you nearby clients and to guide them to you.',
  'Touche « Autoriser la position ». Si la localisation du téléphone est éteinte, touche « Activer la localisation ».':
      'Tap “Allow location”. If the phone’s location is off, tap “Turn on location”.',
  'Sans ta position, Voyages, Activité et Compte restent ouverts.':
      'Without your location, Trips, Activity and Account stay open.',
  'Passe en ligne':
      'Go online',
  '« Où vas-tu ? » est facultatif. Avec une direction, tu reçois seulement des clients en partagé, proches de toi, qui vont dans ton sens.':
      '“Where are you going?” is optional. With a direction, you only receive shared-ride clients near you, going your way.',
  'Sans direction, tu fais une course à la fois, en partagé ou en VIP (la voiture entière pour un seul client).':
      'Without a direction, you do one ride at a time, shared or VIP (the whole car for a single client).',
  'Hors ligne, « Me prévenir des courses près de moi » t’envoie une notification quand un client cherche près de l’endroit où tu t’es arrêté.':
      'Offline, “Tell me about rides near me” sends you a notification when a client is looking near the place where you stopped.',
  'Accepte une course':
      'Accept a ride',
  'Une proposition montre le mode (partagé ou VIP), les places, le prix, ta part, le temps de route jusqu’au client et le détour.':
      'An offer shows the mode (shared or VIP), the seats, the price, your share, the driving time to the client and the detour.',
  'Tu as 30 secondes : « Accepter » ou glisse vers la droite ; « Refuser » ou glisse vers la gauche.':
      'You have 30 seconds: “Accept” or swipe right; “Decline” or swipe left.',
  'Un client refusé peut te revenir une minute plus tard s’il cherche encore.':
      'A declined client may come back to you a minute later if they are still looking.',
  'Va chercher le client':
      'Pick up the client',
  'Après ton accord, le client a 3 minutes pour payer. Attends le message « Course payée : rends-toi au point de départ ».':
      'After you accept, the client has 3 minutes to pay. Wait for the message “Ride paid: go to the pickup point”.',
  'Tu vois le prénom du client, rien d’autre.':
      'You see the client’s first name, nothing else.',
  'Une fois sur place, touche « Je suis arrivé au départ ».':
      'Once there, tap “I have arrived at pickup”.',
  'Fais monter le client':
      'Let the client in',
  'Demande au client son code à 6 chiffres, affiché sur son téléphone, et saisis-le. Sans le bon code, la course ne commence pas.':
      'Ask the client for their 6-digit code, shown on their phone, and enter it. Without the right code, the ride does not start.',
  'Après 5 minutes d’attente au point de départ, tu peux déclarer « Client absent ». Le client est remboursé.':
      'After 5 minutes of waiting at the pickup point, you can report “Client absent”. The client is refunded.',
  'Trop de codes faux bloquent l’embarquement : contacte alors l’assistance Ouimoon.':
      'Too many wrong codes block boarding: then contact Ouimoon support.',
  'Termine la course':
      'Finish the ride',
  'Conduis le client jusqu’à l’arrivée, puis touche « Terminer la course ».':
      'Drive the client to the destination, then tap “Finish the ride”.',
  'Ta part arrive tout de suite dans tes gains : Compte, puis « Mon argent ».':
      'Your share goes straight into your earnings: Account, then “My money”.',
  'Un souci pendant la course : touche « Signaler un problème ».':
      'A problem during the ride: tap “Report a problem”.',
  'Voyages entre villes':
      'Trips between cities',
  'Publie un voyage':
      'Publish a trip',
  'Dans l’onglet Voyages, touche « Publier un voyage » : départ, escales s’il y en a, arrivée, avec la date et l’heure de chaque arrêt.':
      'In the Trips tab, tap “Publish a trip”: departure, stops if any, arrival, with the date and time of each stop.',
  'Fixe un prix par place pour chaque trajet possible entre tes arrêts, de 1 à 10 000 F.':
      'Set a price per seat for each possible journey between your stops, from 1 to 10,000 F.',
  'Aucun abonnement n’est demandé pour les voyages. Ouimoon garde 10 % du prix.':
      'No subscription is needed for trips. Ouimoon keeps 10% of the price.',
  'Embarque tes passagers':
      'Board your passengers',
  'Au départ, demande à chaque passager son code à 6 chiffres. Seul un passager qui a payé peut embarquer.':
      'At departure, ask each passenger for their 6-digit code. Only a passenger who has paid can board.',
  'Tu es payé à l’embarquement de chaque passager.':
      'You are paid when each passenger boards.',
  'Au départ, touche « Démarrer le voyage ». Sinon, 1 h après l’heure prévue, un passager peut annuler et tout récupérer, et tu ne peux pas déclarer un absent.':
      'When you leave, tap “Start the trip”. Otherwise, 1 h after the planned time, a passenger can cancel and get everything back, and you cannot declare an absence.',
  'Un passager absent se déclare 10 min après l’heure prévue à son arrêt, si ta voiture l’y a attendu : voyage démarré, Ouimoon ouvert, position allumée. 30 % du prix sont retenus, dont la moitié pour toi. Il peut contester pendant 48 h.':
      'Mark a passenger absent 10 min after the planned time at their stop, if your car waited there: trip started, Ouimoon open, location on. 30% of the price is kept, half of it for you. They have 48 h to dispute it.',
  'Si un passager annule moins de 12 h avant le départ, 15 % sont retenus (30 % à moins de 3 h), dont la moitié pour toi.':
      'If a passenger cancels less than 12 h before departure, 15% is kept (30% under 3 h), half of it for you.',
  'Si tu annules ton voyage, chaque passager est remboursé en entier.':
      'If you cancel your trip, each passenger is refunded in full.',
  'Ton argent et ton accès':
      'Your money and your access',
  'Ce que tu gagnes':
      'What you earn',
  'Le client paie par MTN Mobile Money, Orange Money ou son crédit Ouimoon. Jamais d’espèces.':
      'The client pays by MTN Mobile Money, Orange Money or their Ouimoon credit. Never cash.',
  'Demander des espèces à un client est interdit : un signalement vaut un avertissement, puis la suspension de ton compte.':
      'Asking a client for cash is forbidden: a report means a warning, then the suspension of your account.',
  'Paie toujours dans Ouimoon, jamais en espèces : sinon, ni remboursement ni assistance. Un chauffeur te demande des espèces ? Signale-le.':
      'Always pay in Ouimoon, never in cash: otherwise there is no refund and no help. A driver asks you for cash? Report it.',
  'Ton argent est mis en sécurité chez Ouimoon. Ton chauffeur est payé seulement à la fin. Si la course ne se fait pas, tout revient dans ton crédit.':
      'Ouimoon keeps your money safe. Your driver is paid only at the end. If the ride does not happen, everything comes back to your credit.',
  'Ton chauffeur les reçoit seulement à la fin de la course. Si elle ne se fait pas, tout revient dans ton crédit Ouimoon.':
      'Your driver receives it only at the end of the ride. If the ride does not happen, everything comes back to your Ouimoon credit.',
  'Une part va à ton chauffeur quand tu montes, le reste quand tu es arrivé. S’il annule avant le départ, tout revient dans ton crédit Ouimoon.':
      'One part goes to your driver when you get in, the rest when you have arrived. If they cancel before departure, everything comes back to your Ouimoon credit.',
  'Un problème ? Signale-le : l’assistance peut te rembourser.':
      'A problem? Report it: support can refund you.',
  '{refundXaf} F sont revenus dans ton crédit Ouimoon.':
      '{refundXaf} F came back to your Ouimoon credit.',
  'Ton argent est mis en sécurité chez Ouimoon : une part va à ton chauffeur quand tu montes, le reste quand tu es arrivé.':
      'Ouimoon keeps your money safe: one part goes to your driver when you get in, the rest when you have arrived.',
  'Où va mon argent quand je paie ?':
      'Where does my money go when I pay?',
  'Il est mis en sécurité chez Ouimoon : tu le vois dans « Mon argent », à part de ton crédit. En ville, ton chauffeur le reçoit seulement à la fin, quand tu dis que tu es bien arrivé. Si tu ne réponds pas, il est payé 10 minutes après quand ton téléphone est au point d’arrivée. Sinon, il est payé 1 h après, sauf si ton téléphone est loin de l’arrivée : l’assistance décide alors. Pour un voyage, il reçoit une part quand tu montes et le reste quand tu es arrivé. Si la course ne se fait pas, tout revient dans ton crédit Ouimoon.': 'It is kept safe by Ouimoon: you see it in “My money”, apart from your credit. In town, your driver only gets it at the end, when you say you have arrived. If you do not answer, they are paid 10 minutes later when your phone is at the destination. Otherwise they are paid 1 h later, unless your phone is far from the destination: support then decides. For a trip, they get a part when you board and the rest when you have arrived. If the ride does not happen, everything comes back to your Ouimoon credit.',
  'Argent en sécurité':
      'Money kept safe',
  'Ni dans ton crédit, ni chez ton chauffeur.':
      'Not in your credit, nor with your driver.',
  'Voyage réservé le {moment}':
      'Trip booked on {moment}',
  'Payé au chauffeur quand tu montes.':
      'Paid to the driver when you get in.',
  'Payé à ton chauffeur dès que tu confirmes ton arrivée.': 'Paid to your driver as soon as you confirm your arrival.',
  'Attend ta réponse : es-tu bien arrivé ?':
      'Waits for your answer: did you arrive?',
  'Bloqué. L’assistance étudie, puis décide : remboursé ou payé au chauffeur.':
      'Blocked. Support looks into it, then decides: refunded or paid to the driver.',
  'Va être payé à ton chauffeur, sauf si tu signales un problème.':
      'About to be paid to your driver, unless you report a problem.',
  'Va être payé à ton chauffeur.':
      'About to be paid to your driver.',
  'Payé à ton chauffeur seulement à la fin. Revient dans ton crédit si la course ne se fait pas.':
      'Paid to your driver only at the end. Comes back to your credit if the ride does not happen.',
  '{xaf} F en sécurité chez Ouimoon':
      '{xaf} F kept safe by Ouimoon',
  '+ {xaf} F en sécurité':
      '+ {xaf} F kept safe',
  'Espèces demandées':
      'Cash requested',
  'Ta part est affichée avant que tu acceptes. Par exemple : pour une place à 580 F, ta part est de 493 F ; pour un VIP à 900 F, elle est de 765 F.':
      'Your share is shown before you accept. For example: for a 580 F seat, your share is 493 F; for a 900 F VIP ride, it is 765 F.',
  'Taxi et particulier ont les mêmes prix et la même commission.':
      'Taxi and private drivers have the same prices and the same commission.',
  'Retire ton argent':
      'Withdraw your money',
  'Ce numéro s’ajoute dans Compte, puis « Moyens de connexion ».':
      'This number is added in Account, then “Sign-in methods”.',
  'Ton accès de particulier':
      'Your access as a private driver',
  'Après l’approbation, un accès provisoire te permet de faire ta première course.':
      'After approval, temporary access lets you do your first ride.',
  'Le taxi n’a pas d’abonnement, et les voyages n’en demandent jamais.':
      'Taxis have no subscription, and trips never need one.',
  'Le réglage n’a pas pu être enregistré. Réessaie.':
      'The setting could not be saved. Try again.',
  'Passer chauffeur taxi ?':
      'Switch to taxi driver?',
  'Plutôt chauffeur taxi ?': 'Taxi driver instead?',
  'Plutôt chauffeur particulier ?': 'Private driver instead?',
  'Ton dossier n’est pas encore envoyé : il change de type. Ta voiture, tes photos et tes papiers déjà donnés sont gardés ; seules les pièces du nouveau type te seront demandées.':
      'Your file has not been sent yet: it changes type. Your car, photos and papers already given are kept; only the documents of the new type will be asked for.',
  'Devenir taxi': 'Become a taxi driver',
  'Devenir particulier': 'Become a private driver',
  'Tu t’es trompé de type ?': 'Picked the wrong type?',
  'Passer chauffeur particulier ?':
      'Switch to private driver?',
  'Une fois approuvé, il remplace l’ancien. S’il est refusé, rien ne change.':
      'Once approved, it replaces the old one. If it is refused, nothing changes.',
  'Ton abonnement de particulier s’arrête ; les jours déjà payés ne sont pas remboursés.':
      'Your private driver subscription stops; days already paid are not refunded.',
  'Annuler':
      'Cancel',
  'Changer':
      'Change',
  'À compléter':
      'To complete',
  'En cours d’examen':
      'Under review',
  'Correction demandée':
      'Correction requested',
  'Approuvé':
      'Approved',
  'Refusé':
      'Refused',
  'Mon profil chauffeur':
      'My driver profile',
  'Devenir chauffeur':
      'Become a driver',
  'Ta dernière demande n’a pas reçu de réponse. Reprends-la pour continuer.':
      'Your last request got no answer. Resume it to continue.',
  'Reprendre ma demande':
      'Resume my request',
  'Ton dossier n’a pas pu être lu. Vérifie ta connexion puis réessaie.':
      'Your application could not be read. Check your connection and try again.',
  'Ta connexion doit d’abord être confirmée. Reconnecte-toi puis reviens ici.':
      'Your sign-in must be confirmed first. Sign in again, then come back here.',
  'Choisis ton type de chauffeur. Un seul profil à la fois.':
      'Choose your type of driver. One profile at a time.',
  'Sans abonnement':
      'No subscription',
  'Actif pendant le changement':
      'Active during the change',
  'Mode chauffeur':
      'Driver mode',
  'Me prévenir des courses près de moi':
      'Tell me about rides near me',
  'Hors ligne, une notification quand un client cherche près de l’endroit où tu t’es arrêté, pendant 12 h. Seul le quartier est gardé, jamais ta position exacte.':
      'Offline, a notification when a client is looking near where you stopped, for 12 h. Only the neighbourhood is kept, never your exact location.',
  'Changement de situation':
      'Change of situation',
  'Un agent examine ton dossier.':
      'An agent is reviewing your application.',
  'Un agent examine ton dossier. Il a ce qu’il faut pour le valider : le reste peut attendre.':
      'An agent is reviewing your file. They have what they need to approve it: the rest can wait.',
  'Guide du chauffeur : toutes les étapes':
      'Driver’s guide: every step',
  'Chauffeur {v1}':
      'Driver: {v1}',
  'Voyage entre villes':
      'Trip between cities',
  '{title} · {v1} · {priceXaf} F':
      '{title} · {v1} · {priceXaf} F',
  'Contester la décision':
      'Dispute the decision',
  'Répondre':
      'Reply',
  'Contestation envoyée : l’examen est rouvert.':
      'Dispute sent: the review is reopened.',
  'Réponse envoyée.':
      'Reply sent.',
  'Course en ville':
      'Ride in town',
  'Signaler un problème':
      'Report a problem',
  'Contester le paiement':
      'Dispute the payment',
  'Possible {v1}.':
      'Possible {v1}.',
  'Suivi':
      'Follow-up',
  'Client':
      'Client',
  'Chauffeur':
      'Driver',
  'Course':
      'Ride',
  'Voyages':
      'Trips',
  'Activité':
      'Activity',
  'Compte':
      'Account',
  'Conduire':
      'Drive',
  'Terminée':
      'Finished',
  'Annulée':
      'Cancelled',
  'Annulée par le chauffeur':
      'Cancelled by the driver',
  'Absent au départ':
      'Absent at pickup',
  'Non payée':
      'Not paid',
  ' · remboursé {refund} F':
      ' · refunded {refund} F',
  'L’activité n’a pas pu être lue. Tire vers le bas pour réessayer.':
      'Your activity could not be read. Pull down to try again.',
  '{v1} · {priceXaf} F · {outcome}':
      '{v1} · {priceXaf} F · {outcome}',
  'À payer':
      'To pay',
  'Payé':
      'Paid',
  '{v1} · {totalXaf} F · {outcome}':
      '{v1} · {totalXaf} F · {outcome}',
  'Avant':
      'Front',
  'Historique':
      'History',
  'accès provisoire':
      'temporary access',
  'abonnement nécessaire':
      'subscription needed',
  'réservations bloquées':
      'bookings blocked',
  'Changer mon nom':
      'Change my name',
  'Mon argent':
      'My money',
  'Conduire avec Ouimoon':
      'Drive with Ouimoon',
  'Vérifier mon identité':
      'Verify my identity',
  'Offres et codes promo':
      'Offers and promo codes',
  'Moyens de connexion':
      'Sign-in methods',
  'Mes données':
      'My data',
  'Se déconnecter':
      'Sign out',
  'Clair (noir et blanc)':
      'Light (black and white)',
  'Cameroun (vert, rouge, jaune)':
      'Cameroon (green, red, yellow)',
  'Enregistrer':
      'Save',
  'Les courses et les voyages se conduisent dans l’application Ouimoon Chauffeur. Installe-la, puis connecte-toi avec ce même compte : ton dossier, tes gains et ton identité t’y attendent.':
      'Rides and trips are driven in the Ouimoon Chauffeur app. Install it, then sign in with this same account: your application, your earnings and your identity are waiting for you there.',
  'Installer Ouimoon Chauffeur':
      'Install Ouimoon Chauffeur',
  'Ouvre l’app Réglages de ton iPhone, puis « Confidentialité et sécurité », puis « Service de localisation ». Active-le.':
      'Open the Settings app of your iPhone, then “Privacy & Security”, then “Location Services”. Turn it on.',
  'Plus bas dans cette liste, touche le navigateur que tu utilises (pour Safari : « Sites web Safari »), puis « Lorsque l’app est active ».':
      'Further down this list, tap the browser you use (for Safari: “Safari Websites”), then “While Using the App”.',
  'Reviens ici et touche « J’ai autorisé ». Si l’iPhone pose la question, touche « Autoriser ».':
      'Come back here and tap “I have allowed it”. If the iPhone asks, tap “Allow”.',
  'Garde le doigt sur l’icône Ouimoon de ton écran d’accueil, puis touche « Infos sur l’appli ».':
      'Keep your finger on the Ouimoon icon of your home screen, then tap “App info”.',
  'Touche « Autorisations », puis « Position », puis autorise.':
      'Tap “Permissions”, then “Location”, then allow it.',
  'Reviens ici et touche « J’ai autorisé ».':
      'Come back here and tap “I have allowed it”.',
  'Touche l’icône à gauche de l’adresse du site, en haut.':
      'Tap the icon left of the website’s address, at the top.',
  'Ta position est encore refusée. Relance Ouimoon ; si l’iPhone refuse toujours, ouvre {site} dans Safari.':
      'Your location is still refused. Restart Ouimoon; if the iPhone still refuses, open {site} in Safari.',
  'Ta position est encore refusée. Relance Ouimoon après avoir changé le réglage.':
      'Your location is still refused. Restart Ouimoon after changing the setting.',
  'Ta position est encore refusée.':
      'Your location is still refused.',
  'ton navigateur':
      'your browser',
  'Vérifie que la localisation du téléphone est activée : fais glisser le haut de l’écran vers le bas deux fois et touche « Position » (ou « Localisation »).':
      'Check that the phone’s location is on: swipe down from the top of the screen twice and tap “Location”.',
  'Si {browser} n’a pas le droit lui-même : ouvre les Paramètres du téléphone, puis « Applications », « {browser} », « Autorisations », « Position » (ou « Localisation »), et autorise-la quand l’appli est utilisée.':
      'If {browser} itself is not allowed: open the phone’s Settings, then “Apps”, “{browser}”, “Permissions”, “Location”, and allow it while the app is in use.',
  'Tu es dans le navigateur d’une autre app (Facebook, Instagram…). Touche les trois points ou le bouton de partage, puis choisis d’ouvrir la page dans Safari.':
      'You are in another app’s browser (Facebook, Instagram…). Tap the three dots or the share button, then choose to open the page in Safari.',
  'Dans Safari, touche « Autoriser » quand la question de la position s’affiche.':
      'In Safari, tap “Allow” when the location question appears.',
  'Tu es dans le navigateur d’une autre app (Facebook, Instagram…). Touche les trois points en haut, puis choisis d’ouvrir la page dans Chrome.':
      'You are in another app’s browser (Facebook, Instagram…). Tap the three dots at the top, then choose to open the page in Chrome.',
  'Dans Chrome, touche « Autoriser » quand la question de la position s’affiche.':
      'In Chrome, tap “Allow” when the location question appears.',
  'Plus bas dans cette liste, touche « Sites web Safari », choisis « Lorsque l’app est active » et active « Position exacte ».':
      'Further down this list, tap “Safari Websites”, choose “While Using the App” and turn on “Precise Location”.',
  'Toujours refusé ? Dans Safari, touche le bouton à gauche de l’adresse du site, ouvre les réglages du site web et autorise la position.':
      'Still refused? In Safari, tap the button left of the website’s address, open the website settings and allow the location.',
  'Plus bas dans cette liste, touche « {browser} », choisis « Lorsque l’app est active » et active « Position exacte ».':
      'Further down this list, tap “{browser}”, choose “While Using the App” and turn on “Precise Location”.',
  'Si « Position » n’y est pas : ouvre {site} dans {browser}, touche l’icône à gauche de l’adresse, puis autorise la position.':
      'If “Location” is not there: open {site} in {browser}, tap the icon left of the address, then allow the location.',
  'Dans Chrome, touche l’icône à gauche de l’adresse du site (ou ⋮ puis « Commandes du site »), puis « Autorisations », et autorise « Position ».':
      'In Chrome, tap the icon left of the website’s address (or ⋮ then “Site controls”), then “Permissions”, and allow “Location”.',
  'Dans Samsung Internet, touche le cadenas à gauche de l’adresse du site et autorise la localisation.':
      'In Samsung Internet, tap the padlock left of the website’s address and allow the location.',
  'Dans Firefox, touche ⋮, puis « Paramètres », puis « Paramètres des sites », et autorise la position pour {site}.':
      'In Firefox, tap ⋮, then “Settings”, then “Site settings”, and allow the location for {site}.',
  'Dans Opera, ouvre le menu, puis « Paramètres », « Confidentialité » et « Paramètres du site », et autorise la position. Si la position reste fausse, désactive « Économies de données ».':
      'In Opera, open the menu, then “Settings”, “Privacy” and “Site settings”, and allow the location. If the location stays wrong, turn off “Data savings”.',
  'Touche l’icône à gauche de l’adresse du site, puis ouvre les autorisations et autorise la position.':
      'Tap the icon left of the website’s address, then open the permissions and allow the location.',
  'Clique sur le cadenas à gauche de l’adresse du site, puis « Autorisations pour ce site », et mets « Emplacement » sur « Autoriser ».':
      'Click the padlock left of the website’s address, then “Permissions for this site”, and set “Location” to “Allow”.',
  'Si l’ordinateur ne donne toujours pas de position, active sa localisation dans ses réglages de confidentialité.':
      'If the computer still gives no location, turn its location on in its privacy settings.',
  'Reviens ici et clique sur « J’ai autorisé ».':
      'Come back here and click “I have allowed it”.',
  'Clique sur l’icône des autorisations à gauche de l’adresse du site, puis retire le blocage de « Accéder à votre position ».':
      'Click the permissions icon left of the website’s address, then remove the block on “Access your location”.',
  'Dans le menu « Safari », ouvre « Réglages », puis « Sites web », puis « Emplacement », et mets {site} sur « Autoriser ».':
      'In the “Safari” menu, open “Settings”, then “Websites”, then “Location”, and set {site} to “Allow”.',
  'Clique sur l’icône à gauche de l’adresse du site, puis « Paramètres des sites », et mets « Position » sur « Autoriser ».':
      'Click the icon left of the website’s address, then “Site settings”, and set “Location” to “Allow”.',
  'Quitter':
      'Leave',
  'Le chauffeur est prévenu. Si tu as déjà payé, tu es remboursé en entier. Tu ne pourras pas revenir en arrière.':
      'The driver is told. If you have already paid, you are refunded in full. You cannot go back.',
  'Choisis ta direction dans la liste qui s’affiche, ou efface-la.':
      'Choose your direction in the list shown, or clear it.',
  'Écrire le code du client':
      'Type the client’s code',
  'Demande son code au client':
      'Ask the client for the code',
  'Demande son code à {who}':
      'Ask {who} for the code',
  '6 chiffres, affichés sur son téléphone.':
      '6 digits, shown on their phone.',
  '{count} chiffres sur 6':
      '{count} of 6 digits',
  'Effacer le dernier chiffre':
      'Delete the last digit',
  'Le code du passager a 6 chiffres.':
      'The passenger’s code has 6 digits.',
  'Trop de demandes pour l’instant. Réessaie plus tard.':
      'Too many requests for now. Try again later.',
  'Tu as déjà trop de demandes en cours (5 au plus) ou publiées aujourd’hui (10 au plus). Annule une demande, ou réessaie demain.':
      'You already have too many open requests (5 at most) or published today (10 at most). Cancel one, or try again tomorrow.',
  'Écris la ville de départ et la ville d’arrivée.':
      'Write the departure town and the arrival town.',
  'Envoyer sans date de validité ?':
      'Send without an expiry date?',
  'Ta pièce porte une date de fin ? Touche « Ne pas envoyer », puis recommence et choisis cette date. Elle n’en porte pas ? Envoie-la ainsi.':
      'Does your document show an end date? Tap “Do not send”, then start again and choose that date. It shows none? Send it as it is.',
  'Ne pas envoyer':
      'Do not send',
  'Envoyer sans date':
      'Send without a date',
  'Rien de nouveau à enregistrer : remplis d’abord un champ vide.':
      'Nothing new to save: fill in an empty field first.',
  'Relancer Ouimoon':
      'Restart Ouimoon',
  'Vérification…':
      'Checking…',
  'Ta voiture ne peut pas proposer autant de places. Choisis-en moins.':
      'Your car cannot offer that many seats. Choose fewer.',
  'Voyage refusé : vérifie les lieux, les heures (départ dans 1 h au moins) et les prix.':
      'Trip refused: check the places, the times (leaving in at least 1 h) and the prices.',
  'Complète d’abord ta voiture : il manque son nombre de places.':
      'Complete your car first: its number of seats is missing.',
  'Il manque le nombre de places de ta voiture':
      'Your car’s number of seats is missing',
  'Sans lui, aucun voyage ne peut être publié. Ajoute-le, puis reviens ici.':
      'Without it, no trip can be published. Add it, then come back here.',
  'Compléter ma voiture':
      'Complete my car',
  'Le départ doit être au moins 1 h après maintenant. Choisis une heure plus tard.':
      'The departure must be at least 1 h from now. Choose a later time.',
  'Le départ doit être dans les 60 jours qui viennent.':
      'The departure must be within the next 60 days.',
  'Un voyage dure 48 h au plus entre le départ et l’arrivée.':
      'A trip lasts 48 h at most between departure and arrival.',
  'Escale retirée.':
      'Stop removed.',
  'Remettre':
      'Put back',
  'Retirer cette escale':
      'Remove this stop',
  'Quitter sans publier ?':
      'Leave without publishing?',
  'Ce que tu as écrit sera perdu.':
      'What you wrote will be lost.',
  'Publication en cours…':
      'Publishing…',
  'Ouvre les réglages du téléphone, puis Applications, Ouimoon Chauffeur, Autorisations, Position.':
      'Open the phone settings, then Apps, Ouimoon Chauffeur, Permissions, Location.',
  'Active la localisation du téléphone':
      'Turn on the phone’s location',
  'Activer la localisation':
      'Turn on location',
  'Autorise la position dans les réglages':
      'Allow location in the settings',
  'Ouvrir les réglages':
      'Open settings',
  'Autorise ta position pour conduire':
      'Allow your location to drive',
  'Autoriser la position':
      'Allow location',
  'Pour conduire avec Ouimoon, ta position est obligatoire : elle sert à te proposer les clients près de toi et à les guider jusqu’à toi. Sans elle, tu gardes tes voyages, ton activité et ton compte.':
      'To drive with Ouimoon, your location is required: it is used to offer you clients near you and to guide them to you. Without it, you keep your trips, your activity and your account.',
  'J’ai autorisé':
      'I have allowed it',
  'La session n’est plus acceptée. Les données de connexion locales ont été effacées. Reconnecte-toi pour continuer.':
      'The session is no longer accepted. The local sign-in data has been erased. Sign in again to continue.',
  'Une modification de profil reste à reprendre. Reprends-la pour connaître son résultat.':
      'A profile change is still to be resumed. Resume it to know its result.',
  'La session est refusée par le serveur. Les données de connexion locales ont été effacées.':
      'The session was refused by the server. The local sign-in data has been erased.',
  'Déconnexion confirmée.':
      'Signed out.',
  'Ton compte Google est associé : il ouvre maintenant ce compte Ouimoon.':
      'Your Google account is linked: it now opens this Ouimoon account.',
  'Tes retraits iront à ce numéro.':
      'Your withdrawals will go to this number.',
  'Trop de demandes. Réessaie dans une minute.':
      'Too many requests. Try again in a minute.',
  'Trop de demandes. Réessaie dans {minutes} minutes.':
      'Too many requests. Try again in {minutes} minutes.',
  'Trop de demandes. Réessaie dans {hours} heures.':
      'Too many requests. Try again in {hours} hours.',
  '−{discountValue} % (jusqu’à {v1})':
      '−{discountValue}% (up to {v1})',
  'Sur ta prochaine course':
      'On your next ride',
  'Sur tes {ridesLeft} prochaines courses':
      'On your next {ridesLeft} rides',
  'Arrière avec plaque lisible':
      'Back with readable plate',
  'Côté gauche':
      'Left side',
  'Côté droit':
      'Right side',
  'Habitacle avant':
      'Front interior',
  'Habitacle arrière':
      'Back interior',
  'Absence contestée':
      'Absence disputed',
  'Sécurité':
      'Safety',
  'Comportement':
      'Behaviour',
  'Paiement':
      'Payment',
  'Véhicule':
      'Vehicle',
  'Objet oublié':
      'Lost item',
  'Retard':
      'Delay',
  'Autre':
      'Other',
  'Sans suite':
      'No further action',
  'Remboursement à étudier':
      'Refund to consider',
  'Avertissement au chauffeur':
      'Warning to the driver',
  'Revue du compte':
      'Account review',
  'Adresse e-mail':
      'E-mail address',
  'Masquer le mot de passe':
      'Hide password',
  'Afficher le mot de passe':
      'Show password',
  'Renvoyer le code dans {_left} s':
      'Resend the code in {_left} s',
  'Renvoyer le code':
      'Resend the code',
  'La connexion avec Google est indisponible sur cet appareil pour le moment.':
      'Google sign-in is not available on this device for now.',
  'S’inscrire avec Google':
      'Sign up with Google',
  'Se connecter avec Google':
      'Sign in with Google',
  'Associer mon compte Google':
      'Link my Google account',
  'La caméra s’est fermée quand tu as quitté l’application. Recommence quand tu es prêt.':
      'The camera closed when you left the app. Start again when you are ready.',
  'Ce téléphone n’a pas de caméra utilisable. Fais la vidéo depuis un autre téléphone, avec ton compte.':
      'This phone has no usable camera. Record the video from another phone, with your account.',
  'Ouimoon n’a pas accès à la caméra. Autorise-la dans les réglages du téléphone, puis réessaie.':
      'Ouimoon has no access to the camera. Allow it in the phone settings, then try again.',
  'La caméra n’a pas pu s’ouvrir. Ferme les autres applications qui l’utilisent, puis réessaie.':
      'The camera could not open. Close the other apps using it, then try again.',
  'L’enregistrement n’a pas pu commencer. Réessaie.':
      'Recording could not start. Try again.',
  'La vidéo n’a pas pu être enregistrée. Recommence.':
      'The video could not be saved. Start again.',
  'La vidéo est trop lourde. Recommence en filmant moins longtemps (10 secondes suffisent).':
      'The video is too large. Start again and film for less time (10 seconds is enough).',
  'Cette vidéo ne peut pas être lue. Recommence.':
      'This video cannot be played. Start again.',
  'Mise à jour nécessaire':
      'Update needed',
  'Cette version de l’application ne peut pas envoyer la vidéo. Mets-la à jour.':
      'This version of the app cannot send the video. Update it.',
  'Ta vidéo':
      'Your video',
  'Mets-toi dans un endroit bien éclairé, sans lumière derrière toi.':
      'Stand in a well-lit place, with no light behind you.',
  'Garde ton visage dans le cadre du haut, sans lunettes de soleil ni casquette.':
      'Keep your face in the top frame, without sunglasses or a cap.',
  'Approche le recto de ta carte du cadre du bas, jusqu’à ce que ton nom et ta photo se lisent bien.':
      'Bring the front of your card close to the bottom frame, until your name and photo are easy to read.',
  'Entre 4 et 20 secondes. Le son n’est pas enregistré.':
      'Between 4 and 20 seconds. Sound is not recorded.',
  'J’accepte que l’équipe Ouimoon regarde cette vidéo pour vérifier mon identité.':
      'I agree that the Ouimoon team watches this video to verify my identity.',
  'Elle est gardée chiffrée et effacée 30 jours après la décision. Seule la décision est conservée.':
      'It is kept encrypted and erased 30 days after the decision. Only the decision is kept.',
  'Ouvrir la caméra':
      'Open the camera',
  'Encore 1 envoi possible aujourd’hui.':
      '1 more upload possible today.',
  'Encore {sendingsLeft} envois possibles aujourd’hui.':
      '{sendingsLeft} more uploads possible today.',
  'Tu as envoyé 5 vidéos en 24 heures. Tu pourras en envoyer une nouvelle demain.':
      'You have sent 5 videos in 24 hours. You can send a new one tomorrow.',
  'Identité vérifiée':
      'Identity verified',
  'L’équipe a vérifié ta vidéo. Tu n’as plus rien à faire.':
      'The team has checked your video. You have nothing more to do.',
  'Vidéo envoyée':
      'Video sent',
  'L’équipe Ouimoon va la regarder. Tu peux en envoyer une nouvelle si la première n’était pas nette : elle remplacera l’ancienne.':
      'The Ouimoon team will watch it. You can send a new one if the first was not sharp: it will replace the old one.',
  'Vidéo à refaire':
      'Video to redo',
  'L’équipe n’a pas pu vérifier ton identité.':
      'The team could not verify your identity.',
  'Pas encore de vidéo':
      'No video yet',
  'Tu n’as pas encore envoyé ta vidéo avec ta carte d’identité.':
      'You have not sent your video with your ID card yet.',
  'Place ton visage en haut et ta carte en bas, puis appuie sur le bouton.':
      'Put your face at the top and your card at the bottom, then press the button.',
  'Regarde la caméra.':
      'Look at the camera.',
  'Approche ta carte jusqu’à ce qu’elle soit bien lisible.':
      'Bring your card closer until it is easy to read.',
  'Fermer la caméra':
      'Close the camera',
  'Enregistrement, {_seconds} secondes sur {maxIdentityVideoSeconds}':
      'Recording, {_seconds} seconds of {maxIdentityVideoSeconds}',
  'Caméra prête':
      'Camera ready',
  'Arrêter':
      'Stop',
  'Encore {left} s':
      '{left} s left',
  'Ta vidéo est prête':
      'Your video is ready',
  'Envoyer ma vidéo':
      'Send my video',
  'Envoi en cours. Sur un réseau lent, cela peut prendre une minute.':
      'Sending. On a slow network, this can take a minute.',
  'La réponse n’est pas arrivée. Réessaie : la même vidéo sera reprise, sans compter deux envois.':
      'The answer did not arrive. Try again: the same video will be resumed, without counting two uploads.',
  'Ouimoon ne répond pas pour le moment. Réessaie dans un instant.':
      'Ouimoon is not answering right now. Try again in a moment.',
  'Cette vidéo n’a pas été acceptée (trop courte, trop longue ou illisible). Refais-la.':
      'This video was not accepted (too short, too long or unreadable). Record it again.',
  'La vidéo est trop lourde. Refais-la en filmant moins longtemps.':
      'The video is too large. Record it again and film for less time.',
  'Ce format de vidéo n’est pas pris en charge. Refais-la avec la caméra de l’application.':
      'This video format is not supported. Record it again with the app’s camera.',
  'Ton identité est déjà vérifiée.':
      'Your identity is already verified.',
  'Ta session a pris fin. Reconnecte-toi.':
      'Your session has ended. Sign in again.',
  'Une erreur est survenue. Réessaie.':
      'Something went wrong. Try again.',
  'Arrêter l’enregistrement':
      'Stop recording',
  'Commencer l’enregistrement':
      'Start recording',
  'Ton visage':
      'Your face',
  'Ta carte d’identité':
      'Your ID card',
  'Ce compte Google ouvre déjà un autre compte Ouimoon. Connecte-toi avec lui, ou choisis-en un autre.':
      'This Google account already opens another Ouimoon account. Sign in with it, or choose another one.',
  'Ton compte n’a pas encore d’adresse e-mail : le code ne peut pas t’être envoyé.':
      'Your account has no e-mail address yet: the code cannot be sent to you.',
  'Ce numéro est déjà utilisé par un autre compte.':
      'This number is already used by another account.',
  'Ce compte a déjà son propre compte Google : il ne peut pas être remplacé ici.':
      'This account already has its own Google account: it cannot be replaced here.',
  'L’envoi des e-mails n’est pas encore ouvert. Réessaie plus tard.':
      'Sending e-mails is not open yet. Try again later.',
  'Service momentanément indisponible. Réessaie plus tard.':
      'Service temporarily unavailable. Try again later.',
  'Un numéro mobile à 9 chiffres, commençant par 6.':
      'A 9-digit mobile number starting with 6.',
  'Relire mes moyens de connexion':
      'Reload my sign-in methods',
  'Pour te connecter':
      'To sign in',
  'Pas encore ajoutée':
      'Not added yet',
  'Avec mot de passe':
      'With password',
  'Sans mot de passe':
      'Without password',
  'Compte Google':
      'Google account',
  'Associé':
      'Linked',
  'Non associé':
      'Not linked',
  'Numéro de retrait':
      'Withdrawal number',
  'Enregistré':
      'Saved',
  'Pas encore ajouté':
      'Not added yet',
  'Tes retraits partent vers ce numéro. Pour le changer, un code est envoyé à ton adresse e-mail.':
      'Your withdrawals go to this number. To change it, a code is sent to your e-mail address.',
  'Ajoute le numéro qui recevra tes retraits. Un code est envoyé à ton adresse e-mail pour le confirmer.':
      'Add the number that will receive your withdrawals. A code is sent to your e-mail address to confirm it.',
  'Entre le code envoyé à ton adresse e-mail pour le {payoutPhone}.':
      'Enter the code sent to your e-mail address for {payoutPhone}.',
  'Changer de numéro':
      'Change number',
  'Ajouter mon numéro de retrait':
      'Add my withdrawal number',
  'Numéro Mobile Money':
      'Mobile Money number',
  '6XX XX XX XX':
      '6XX XX XX XX',
  'Recevoir un code par e-mail':
      'Get a code by e-mail',
  'Vérifie les informations saisies.':
      'Check the details you entered.',
  'La session n’est plus acceptée. Recommence la connexion.':
      'The session is no longer accepted. Sign in again.',
  'Cette demande ne correspond pas à l’état du compte. Recommence la connexion.':
      'This request does not match the account’s status. Sign in again.',
  'Trop de tentatives rapprochées. Patiente avant de réessayer.':
      'Too many attempts in a row. Wait before trying again.',
  'Connexion momentanément indisponible. Réessaie plus tard.':
      'Sign-in temporarily unavailable. Try again later.',
  'La réponse n’est pas arrivée. Réessaie la même demande pour retrouver son résultat.':
      'The answer did not arrive. Try the same request again to find its result.',
  'La réponse n’a pas pu être vérifiée. Réessaie la même demande.':
      'The answer could not be checked. Try the same request again.',
  'Le stockage protégé est indisponible. Réessaie avant de poursuivre.':
      'The protected storage is unavailable. Try again before going on.',
  'Ce compte a déjà son propre moyen de connexion de ce type.':
      'This account already has its own sign-in method of this type.',
  'Ce mot de passe est refusé. Choisis-en un plus long et moins courant.':
      'This password is refused. Choose a longer and less common one.',
  'Le profil a changé depuis sa lecture. Relis-le avant de décider quoi faire.':
      'The profile changed since it was read. Reload it before deciding what to do.',
  'La demande enregistrée ne correspond plus à la réponse du serveur. Relis le profil avant de continuer.':
      'The saved request no longer matches the server’s answer. Reload the profile before going on.',
  'La reprise de cette demande a expiré. Relis le profil et choisis ensuite une nouvelle modification.':
      'Resuming this request has expired. Reload the profile, then choose a new change.',
  'Le profil est momentanément indisponible. Réessaie plus tard.':
      'The profile is temporarily unavailable. Try again later.',
  'La réponse est incertaine. Réessaie la même demande pour retrouver son résultat.':
      'The answer is uncertain. Try the same request again to find its result.',
  'La réponse du profil n’a pas pu être vérifiée. Relis-le avant de continuer.':
      'The profile’s answer could not be checked. Reload it before going on.',
  'Le stockage protégé n’a pas accepté la demande. Aucune modification n’a été envoyée.':
      'The protected storage did not accept the request. No change was sent.',
  'Cette action sur le profil ne peut pas être effectuée maintenant.':
      'This profile action cannot be done now.',
  'Le serveur a refusé ce nom sans l’enregistrer. Le profil a été relu ; choisis un autre nom.':
      'The server refused this name without saving it. The profile has been reloaded; choose another name.',
  'Connexion':
      'Sign-in',
  'Déconnexion à terminer':
      'Sign-out to finish',
  'Connexion refusée':
      'Sign-in refused',
  'Enregistrement à terminer':
      'Saving to finish',
  'Connexion expirée':
      'Sign-in expired',
  'Connexion confirmée':
      'Sign-in confirmed',
  'Connexion enregistrée':
      'Sign-in saved',
  'La déconnexion du serveur attend une confirmation. Réessaie lorsque le réseau est disponible.':
      'Signing out from the server is waiting for confirmation. Try again when the network is available.',
  'Le serveur refuse cette session. Son effacement du stockage protégé reste à terminer.':
      'The server refuses this session. Erasing it from the protected storage is still to be finished.',
  'La session n’a pas pu être enregistrée de façon protégée.':
      'The session could not be saved in a protected way.',
  'La connexion a été confirmée. Vérifie ton compte pour retrouver son état et ton accès client.':
      'The sign-in has been confirmed. Check your account to see its status and your client access.',
  'La session est enregistrée, mais ton compte n’est pas encore confirmé. Vérifie-le avant toute utilisation.':
      'The session is saved, but your account is not confirmed yet. Check it before any use.',
  'Terminer l’effacement local':
      'Finish the local erasing',
  'Réessayer l’enregistrement':
      'Try saving again',
  'Actualiser mon compte':
      'Refresh my account',
  'Réessayer la vérification du compte':
      'Try checking the account again',
  'Vérifier mon compte':
      'Check my account',
  'Réessayer la déconnexion':
      'Try signing out again',
  'Parrainage':
      'Referral',
  'Mon profil':
      'My profile',
  'Nom complet':
      'Full name',
  'Relire mon profil':
      'Reload my profile',
  'Enregistrer le nom':
      'Save the name',
  'Apparence':
      'Appearance',
  'Connecte-toi à Ouimoon':
      'Sign in to Ouimoon',
  'Reviens à l’accueil pour te connecter avec ton adresse e-mail et ton mot de passe, ou avec Google.':
      'Go back to the home screen to sign in with your e-mail address and password, or with Google.',
  'Réessayer le stockage protégé':
      'Try the protected storage again',
  'Demande en cours':
      'Request in progress',
  'janvier':
      'January',
  'février':
      'February',
  'mars':
      'March',
  'avril':
      'April',
  'mai':
      'May',
  'juin':
      'June',
  'juillet':
      'July',
  'août':
      'August',
  'septembre':
      'September',
  'octobre':
      'October',
  'novembre':
      'November',
  'décembre':
      'December',
  'jusqu’à {v1}':
      'until {v1}',
  'jusqu’à demain {v1}':
      'until tomorrow {v1}',
  'jusqu’au {v1}':
      'until {v1}',
  'Montant différent du prix affiché':
      'Amount different from the price shown',
  'Payé deux fois':
      'Paid twice',
  'Le chauffeur a demandé plus':
      'The driver asked for more',
  'Trajet non fait ou écourté':
      'Journey not made or cut short',
  'Ce trajet n’a pas été payé : il n’y a pas de paiement à contester.':
      'This journey was not paid: there is no payment to dispute.',
  'Tu pourras signaler un problème une fois le trajet payé.':
      'You can report a problem once the journey is paid.',
  'Ce paiement ne peut pas être contesté : seule une course terminée, ou un voyage où tu es monté, peut l’être.':
      'This payment cannot be disputed: only a finished ride, or a trip you boarded, can be.',
  'Le délai pour contester le paiement de cette course est passé.':
      'The time to dispute the payment for this ride has passed.',
  'Le délai est passé : un paiement se conteste dans les 48\u202fh qui suivent la fin du trajet.':
      'The time has passed: a payment can be disputed within 48 h after the end of the journey.',
  'Explique ce qui s’est passé en {minDisputeLength} caractères au moins.':
      'Explain what happened in at least {minDisputeLength} characters.',
  'Message trop long : 1\u202f000 caractères au plus (moins avec des émojis).':
      'Message too long: 1,000 characters at most (fewer with emojis).',
  'Coche la case pour confirmer que tu as lu l’avertissement.':
      'Tick the box to confirm that you have read the warning.',
  'Trop de demandes. Réessaie plus tard.':
      'Too many requests. Try again later.',
  'Ce trajet est introuvable sur ton compte.':
      'This journey cannot be found on your account.',
  'Cette demande ne correspond plus au serveur. Recommence.':
      'This request no longer matches the server. Start again.',
  'Beaucoup de demandes en peu de temps. Attends un peu, puis réessaie.':
      'Many requests in a short time. Wait a little, then try again.',
  'Signalement indisponible. Réessaie plus tard.':
      'Road reporting is unavailable. Try again later.',
  'Le service est momentanément indisponible. Réessaie plus tard.':
      'The service is temporarily unavailable. Try again later.',
  'La réponse n’est pas arrivée. Réessaie : le même envoi sera repris, sans doublon.':
      'The answer did not arrive. Try again: the same message will be resumed, without duplicates.',
  'Envoi refusé : vérifie le type de problème et le texte (1\u202f000 caractères au plus).':
      'Sending refused: check the type of problem and the text (1,000 characters at most).',
  'Ce paiement ne peut pas être contesté pour l’instant.':
      'This payment cannot be disputed for now.',
  'Ce trajet ne peut pas être signalé : il n’a pas été payé, ou il a pris fin il y a plus de 30 jours.':
      'This journey cannot be reported: it was not paid, or it ended more than 30 days ago.',
  'L’application n’est plus à jour : recharge la page (ou mets l’application à jour), puis réessaie.':
      'The app is out of date: reload the page (or update the app), then try again.',
  'Envoi refusé. Réessaie plus tard.':
      'Sending refused. Try again later.',
  'Tu as déjà un signalement en cours pour ce trajet : l’assistance Ouimoon le suit. Écris-lui dans son suivi.':
      'You already have a report in progress for this journey: Ouimoon support is following it. Write to them in its follow-up.',
  'Signalement envoyé à l’assistance Ouimoon.':
      'Report sent to Ouimoon support.',
  'Seule l’assistance Ouimoon lit ce signalement : l’autre personne ne le verra pas.':
      'Only Ouimoon support reads this report: the other person will not see it.',
  'QR code d’embarquement': 'Boarding QR code',
  'Montre ce QR code au chauffeur': 'Show this QR code to the driver',
  'Ou donne-lui ce code : {code}': 'Or give them this code: {code}',
  'À montrer au chauffeur seulement, à personne d’autre.': 'Show it to the driver only, to nobody else.',
  'Scanner le QR code': 'Scan the QR code',
  'Scanner le QR code du client': 'Scan the client’s QR code',
  'Montrer mon QR code': 'Show my QR code',
  'Ce n’est pas un QR code d’embarquement Ouimoon.': 'This is not an Ouimoon boarding QR code.',
  'La caméra est refusée. Autorise-la dans les réglages, ou saisis le code à 6 chiffres.':
      'The camera is blocked. Allow it in the settings, or type the 6-digit code.',
  'La caméra n’est pas disponible ici. Saisis le code à 6 chiffres.': 'The camera is not available here. Type the 6-digit code.',
  'Saisir le code': 'Type the code',
  'Vise le QR code sur le téléphone du passager.': 'Aim at the QR code on the passenger’s phone.',
  'Ce QR code est celui d’une autre course.': 'This QR code belongs to another ride.',
  'Ce QR code n’est pas celui d’un passager de ce voyage.': 'This QR code is not a passenger’s of this voyage.',
  'Comment le chauffeur t’appelle': 'What the driver calls you',
  'Ton prénom ou un surnom. Le chauffeur ne voit que ce nom, jamais ton nom complet.':
      'Your first name or a nickname. The driver only sees this name, never your full name.',
  'Prénom ou surnom': 'First name or nickname',
  'Ce surnom n’est pas accepté : pas de gros mots, de numéro, d’e-mail ni de lien.': 'This nickname is not accepted: no swear words, phone number, e-mail or link.',
  'Trop de changements aujourd’hui. Réessaie demain.': 'Too many changes today. Try again tomorrow.',
  'Seule l’assistance Ouimoon lit ce que tu écris. L’autre personne voit le sujet de ton signalement et les réponses de l’assistance, jamais tes mots.':
      'Only Ouimoon support reads what you write. The other person sees the subject of your report and support’s replies, never your words.',
  'Le client a écrit à l’assistance.':
      'The passenger wrote to support.',
  'Le chauffeur a écrit à l’assistance.':
      'The driver wrote to support.',
  'Le client conteste la décision.':
      'The passenger disputes the decision.',
  'Objet oublié : l’as-tu trouvé ?': 'Item left behind: did you find it?',
  'Objet trouvé : réponds à l’assistance': 'Item found: reply to support',
  'L’assistance t’a répondu': 'Support has replied to you',
  'L’assistance a pris une décision': 'Support has made a decision',
  'Signalé le {moment}': 'Reported on {moment}',
  'Le chauffeur conteste la décision.':
      'The driver disputes the decision.',
  'En danger maintenant ? Appelle la police ({policeNumber}), la gendarmerie ({gendarmerieNumber}) ou les pompiers ({fireBrigadeNumber}).':
      'In danger now? Call the police ({policeNumber}), the gendarmerie ({gendarmerieNumber}) or the fire brigade ({fireBrigadeNumber}).',
  'Ce qui s’est passé':
      'What happened',
  'Envoyer':
      'Send',
  'Fermer':
      'Close',
  'Choisis le motif.':
      'Choose the reason.',
  'Motif : {_motive}\n{text}':
      'Reason: {_motive}\n{text}',
  'Un paiement se conteste dans les 48\u202fh qui suivent la fin du trajet, 3 fois au plus en 30 jours.':
      'A payment can be disputed within 48 h after the end of the journey, 3 times at most in 30 days.',
  'Ce paiement se conteste {v1} ; 3 contestations au plus en 30 jours.':
      'This payment can be disputed {v1}; 3 disputes at most in 30 days.',
  'Motif':
      'Reason',
  'Ce qui s’est passé, en détail':
      'What happened, in detail',
  '{count} / {minDisputeLength} caractères minimum':
      '{count} / {minDisputeLength} characters minimum',
  '{count} caractères':
      '{count} characters',
  'Envoyer la contestation':
      'Send the dispute',
  'Assistance Ouimoon':
      'Ouimoon support',
  'Réponse sous 24\u202fh.':
      'Answer within 24 h.',
  'Réponse au plus tard le {v1}.':
      'Answer by {v1} at the latest.',
  'Contester':
      'Dispute',
  'Urgence':
      'Emergency',
  'Appeler la police ({policeNumber})':
      'Call the police ({policeNumber})',
  'Appeler la gendarmerie ({gendarmerieNumber})':
      'Call the gendarmerie ({gendarmerieNumber})',
  'Appeler les pompiers ({fireBrigadeNumber})':
      'Call the fire brigade ({fireBrigadeNumber})',
  'Ton téléphone prépare l’appel : appuie ensuite sur son bouton d’appel.':
      'Your phone is preparing the call: then press its call button.',
  'L’appel n’a pas pu s’ouvrir. Compose ce numéro sur ton téléphone :':
      'The call could not open. Dial this number on your phone:',
  'Les notifications sont bloquées sur ce téléphone. Autorise-les dans les réglages du téléphone : Applications, Ouimoon, Notifications.':
      'Notifications are blocked on this phone. Allow them in the phone settings: Apps, Ouimoon, Notifications.',
  'Ce choix n’a pas pu être enregistré. Réessaie.':
      'This choice could not be saved. Try again.',
  'Notifications':
      'Notifications',
  'Ouimoon te fait signe quand c’est utile : des chauffeurs près de toi, des places libres sur un trajet que tu as cherché, la pluie qui arrive. Quelques notifications par jour, jamais la nuit.':
      'Ouimoon lets you know when it helps: drivers near you, free seats on a route you looked for, rain on the way. A few notifications a day, never at night.',
  'Activité et bons plans':
      'Activity and offers',
  'Sur ce téléphone, comme un message.':
      'On this phone, like a message.',
  'Sur ce navigateur, comme un message.':
      'In this browser, like a message.',
  'M’envoyer une notification maintenant':
      'Send me a notification now',
  'Envoyée : elle arrive dans quelques secondes sur ce navigateur.':
      'Sent: it arrives in this browser in a few seconds.',
  'Envoyée : elle arrive dans quelques secondes sur ce téléphone.':
      'Sent: it arrives on this phone in a few seconds.',
  'Ce navigateur n’est plus inscrit. Réactive « Activité et bons plans », puis réessaie.':
      'This browser is no longer signed up. Turn on “Activity and offers” again, then try again.',
  'Ce téléphone n’est plus inscrit. Réactive « Activité et bons plans », puis réessaie.':
      'This phone is no longer signed up. Turn on “Activity and offers” again, then try again.',
  'Trois essais par heure au plus. Réessaie un peu plus tard.':
      'Three tries an hour at most. Try again a little later.',
  'L’envoi n’a pas abouti. Réessaie dans un instant.':
      'Sending did not go through. Try again in a moment.',
  'Les notifications sont bloquées pour ce site. Autorise-les dans les réglages du navigateur, puis réessaie.':
      'Notifications are blocked for this site. Allow them in the browser settings, then try again.',
  'Cet appareil ne peut pas recevoir de notifications. Garde Ouimoon ouvert tant que tu attends ou suis une course ou un voyage : tout s’affiche à l’écran.':
      'This device cannot receive notifications. Keep Ouimoon open while you wait for or follow a ride or a trip: everything shows on the screen.',
  'Les alertes de tes courses et de tes voyages arrivent toujours, comme les e-mails importants (codes, sécurité du compte), quels que soient ces choix.':
      'The alerts about your rides and trips always arrive, like important e-mails (codes, account security), whatever these choices.',
  'Recevoir les bons plans de Ouimoon ?':
      'Get Ouimoon’s offers?',
  'Activer les notifications':
      'Turn on notifications',
  'Plus tard':
      'Later',
  'Code ajouté : {label}. La réduction s’appliquera toute seule à ta prochaine course.':
      'Code added: {label}. The discount will apply by itself to your next ride.',
  'Ce code n’est pas valable : il n’existe pas, il est terminé ou tu l’as déjà utilisé.':
      'This code is not valid: it does not exist, it has ended or you have already used it.',
  'Trop de codes non valables. Réessaie dans 24 heures.':
      'Too many invalid codes. Try again in 24 hours.',
  'Un code compte 4 à 20 lettres ou chiffres.':
      'A code has 4 to 20 letters or digits.',
  'Compte d’examen : ici, seule la course simulée du chauffeur fonctionne.':
      'Review account: here, only the driver’s simulated ride works.',
  'Ta connexion doit être confirmée. Reconnecte-toi.':
      'Your sign-in must be confirmed. Sign in again.',
  'Les offres sont momentanément indisponibles. Réessaie plus tard.':
      'Offers are temporarily unavailable. Try again later.',
  'La réponse n’est pas arrivée. Réessaie : le même code ne compte qu’une fois.':
      'The answer did not arrive. Try again: the same code only counts once.',
  'La réponse n’a pas pu être vérifiée. Réessaie.':
      'The answer could not be checked. Try again.',
  'Jusqu’au {v1}/{v2}/{year}':
      'Until {v1}/{v2}/{year}',
  'Mes offres sur mesure':
      'My tailored offers',
  'Chaque mois, une remise adaptée à tes courses.':
      'Every month, a discount that fits your rides.',
  'Recevoir des offres sur mesure ?':
      'Get tailored offers?',
  'Au début de chaque mois, Ouimoon regarde ton mois passé et te propose une remise adaptée. Certains mois, il n’y en a pas.':
      'At the start of each month, Ouimoon looks at your past month and offers you a discount that fits. Some months, there is none.',
  'Ce qui est regardé :':
      'What is looked at:',
  'tes courses terminées, leur prix, partagées ou VIP, et celles qui ont été remboursées ou signalées.':
      'your finished rides, their price, shared or VIP, and those refunded or reported.',
  'Ton bilan te montre aussi :':
      'Your summary also shows you:',
  'tes voyages et ce que tu as payé.':
      'your long trips and what you paid.',
  'Jamais :':
      'Never:',
  'tes adresses, tes trajets, tes messages.':
      'your addresses, your routes, your messages.',
  'Tu restes libre :':
      'You stay free:',
  'tu peux tout arrêter ici, quand tu veux.':
      'you can stop it all here, whenever you want.',
  'Activer':
      'Turn on',
  'Pas maintenant':
      'Not now',
  'Arrêter tes offres sur mesure ?':
      'Stop your tailored offers?',
  'Ta remise du mois sera perdue, même si tu les réactives plus tard.':
      'You will lose this month’s discount, even if you turn them on again later.',
  'Tes offres sur mesure n’ont pas pu être chargées.':
      'Your tailored offers could not be loaded.',
  'Remise du mois':
      'Discount of the month',
  'Jusqu’au {day} {month}':
      'Until {day} {month}',
  'Aucune remise pour le moment. La prochaine sera calculée le 1er {month}, selon tes courses du mois.':
      'No discount for now. The next one will be worked out on 1 {month}, from your rides of the month.',
  'Ton bilan':
      'Your summary',
  'Aucun trajet':
      'No trips',
  '1 course':
      '1 ride',
  '{n} courses, surtout VIP':
      '{n} rides, mostly VIP',
  '{n} courses, surtout partagées':
      '{n} rides, mostly shared',
  '1 voyage':
      '1 long trip',
  '{n} voyages':
      '{n} long trips',
  '{amount} économisés':
      '{amount} saved',
  'Aucune offre pour le moment':
      'No offers for now',
  'Si on t’a donné un code promo, ajoute-le ci-dessous.':
      'If someone gave you a promo code, add it below.',
  'La réduction s’applique toute seule quand tu paies ta course. Ton chauffeur reçoit son prix normal : c’est Ouimoon qui paie la différence. Une course coûte toujours au moins 100 F.':
      'The discount applies by itself when you pay for your ride. Your driver receives their normal price: Ouimoon pays the difference. A ride always costs at least 100 F.',
  'Ajouter un code promo':
      'Add a promo code',
  'Code promo':
      'Promo code',
  'Ajouter le code':
      'Add the code',
  'Il n’y a plus rien à payer ici : le délai est passé ou c’est déjà payé.':
      'There is nothing left to pay here: the time has passed or it is already paid.',
  'Le solde de cette poche ne suffit pas.':
      'The balance of this pocket is not enough.',
  'Les retraits sont en maintenance pour le moment. Ton argent reste sur ton compte.':
      'Withdrawals are under maintenance for now. Your money stays on your account.',
  'Retraits en maintenance':
      'Withdrawals under maintenance',
  'Les retraits sont en maintenance pour le moment. Ton argent reste sur ton compte Ouimoon, et tu peux toujours payer tes courses avec.':
      'Withdrawals are under maintenance for now. Your money stays on your Ouimoon account, and you can still pay for your rides with it.',
  'Les retraits sont en maintenance pour le moment. Rien n’a été retiré. Ton argent est toujours sur ton compte Ouimoon.\n\nRéessaie plus tard.':
      'Withdrawals are under maintenance for now. Nothing was taken: your money is still on your Ouimoon account.\n\nTry again later.',
  'Essayer quand même':
      'Try anyway',
  'Les retraits sont suspendus le temps d’une vérification. Ton argent reste sur ton compte : réessaie plus tard.':
      'Withdrawals are paused while we run a check. Your money stays on your account: try again later.',
  'Ton crédit Ouimoon ne peut pas dépasser 300 000 F, recharges en attente comprises.':
      'Your Ouimoon credit cannot go over 300,000 F, pending top-ups included.',
  'Un retrait part seulement vers ton numéro de retrait. Ajoute-le ou vérifie-le dans Compte > Moyens de connexion : un code est envoyé à ton adresse e-mail.':
      'A withdrawal only goes to your withdrawal number. Add it or check it in Account > Sign-in methods: a code is sent to your e-mail address.',
  'Seul un chauffeur particulier approuvé peut prendre une période d’abonnement.':
      'Only an approved private driver can take a subscription period.',
  'Vérifie le montant et le numéro (9 chiffres commençant par 6).':
      'Check the amount and the number (9 digits starting with 6).',
  'Le paiement est momentanément indisponible. Réessaie plus tard.':
      'Payment is temporarily unavailable. Try again later.',
  'La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans double paiement.':
      'The answer did not arrive. Try again: the same request will be sent again, without paying twice.',
  'La page de paiement ne s’est pas ouverte. Touche « Ouvrir la page de paiement ».':
      'The payment page did not open. Tap “Open the payment page”.',
  'Termine le paiement de {chargedXaf} F sur la page de paiement, avec ton code secret Mobile Money. Ouimoon vérifie automatiquement…':
      'Finish paying {chargedXaf} F on the payment page, with your Mobile Money PIN. Ouimoon checks automatically…',
  'Confirme le paiement de {chargedXaf} F sur ton téléphone avec ton code secret Mobile Money. Ouimoon vérifie automatiquement…':
      'Confirm the payment of {chargedXaf} F on your phone with your Mobile Money PIN. Ouimoon checks automatically…',
  'Recharge reçue : {chargedXaf} F ajoutés à ton crédit Ouimoon.':
      'Top-up received: {chargedXaf} F added to your Ouimoon credit.',
  'Paiement confirmé.':
      'Payment confirmed.',
  'Paiement reçu après le délai : la réservation n’a pas pu être gardée. L’argent est dans ton crédit Ouimoon.':
      'Payment received after the deadline: the booking could not be kept. The money is in your Ouimoon credit.',
  'Paiement refusé ou annulé. Aucun argent n’a été pris.':
      'Payment refused or cancelled. No money was taken.',
  'Paiement en vérification par Ouimoon : le montant reçu ne correspond pas. L’assistance te recontactera.':
      'Payment being checked by Ouimoon: the amount received does not match. Support will contact you again.',
  'Montant : {amountXaf} F':
      'Amount: {amountXaf} F',
  'Aucun frais à la recharge.':
      'No fee on top-ups.',
  'Numéro qui paie':
      'Paying number',
  'Payer {amountXaf} F':
      'Pay {amountXaf} F',
  'Ouvrir la page de paiement':
      'Open the payment page',
  'Vérifier':
      'Check',
  'Recharge':
      'Top-up',
  'Gain d’un trajet':
      'Trip earnings',
  'Remboursement':
      'Refund',
  'Retrait':
      'Withdrawal',
  'Retrait annulé, rendu':
      'Withdrawal cancelled, returned',
  'Bonus de parrainage':
      'Referral bonus',
  'Bonus de parrainage repris':
      'Referral bonus taken back',
  'Mouvement':
      'Transaction',
  'Gain repris': 'Earnings taken back',
  'Argent rendu': 'Money returned',
  'Tes gains sont négatifs : tes prochaines courses les remettent à zéro.':
      'Your earnings are negative: your next rides bring them back to zero.',
  'Ton crédit est négatif : une recharge le remet à zéro.':
      'Your credit is negative: a top-up brings it back to zero.',
  'Recharger mon crédit':
      'Top up my credit',
  'Retrait de {total} F en cours : tu reçois {amountXaf} F ({feeXaf} F de frais). Il arrive en général en quelques minutes.':
      'Withdrawal of {total} F in progress: you receive {amountXaf} F ({feeXaf} F fee). It usually arrives within a few minutes.',
  'Retrait envoyé : {amountXaf} F sur ton numéro.':
      'Withdrawal sent: {amountXaf} F to your number.',
  'Retrait non envoyé': 'Withdrawal not sent',
  'Le service de paiement n’a pas envoyé l’argent. Tes {total} F sont revenus dans Ouimoon, frais compris : tu n’as rien perdu.\n\nNotre équipe est prévenue. Vérifie que ton numéro est bien un compte {operator}, puis réessaie plus tard.':
      'The payment service did not send the money. Your {total} F are back in Ouimoon, fee included: you have lost nothing.\n\nOur team has been told. Check that your number really is a {operator} account, then try again later.',
  'J’ai compris': 'Got it',
  'Le retrait a échoué : {v1} F ont été rendus, frais compris.':
      'The withdrawal failed: {v1} F have been returned, fee included.',
  'Crédit Ouimoon':
      'Ouimoon credit',
  'Pour payer tes courses. Frais au retrait.':
      'To pay for your rides. Fees on withdrawal.',
  'Mes gains':
      'My earnings',
  'Conduite et parrainage. Frais au retrait.':
      'Driving and referral. Fees on withdrawal.',
  'Recharger':
      'Top up',
  'Retirer':
      'Withdraw',
  'Vérifier le retrait':
      'Check the withdrawal',
  'Récent':
      'Recent',
  'Aucun mouvement pour l’instant.':
      'No transactions yet.',
  'Montant en F ({topupMin} à {topupMax})':
      'Amount in F ({topupMin} to {topupMax})',
  'Entre {topupMin} et {topupMax} F.':
      'Between {topupMin} and {topupMax} F.',
  'Continuer':
      'Continue',
  'Plus tu retires d’un coup, moins tu paies en proportion : {withdrawMin} F coûtent {small} F de frais ({v1}), {big} F coûtent {large} F ({v2}). Un seul gros retrait coûte moins cher que plusieurs petits.':
      'The more you withdraw at once, the less you pay proportionally: {withdrawMin} F cost {small} F in fees ({v1}), {big} F cost {large} F ({v2}). One large withdrawal costs less than several small ones.',
  'Retirer vers mon numéro':
      'Withdraw to my number',
  'Mes gains ({earningsXaf} F)':
      'My earnings ({earningsXaf} F)',
  'Mon crédit ({creditXaf} F)':
      'My credit ({creditXaf} F)',
  'Somme à retirer': 'Sum to withdraw',
  'De {withdrawMin} à {withdrawMax} F, frais compris.': 'From {withdrawMin} to {withdrawMax} F, fee included.',
  'Tu reçois {received} F · frais compris : {fee} F':
      'You receive {received} F · fee included: {fee} F',
  'Frais des gains, sur la somme reçue : {rate} % + {fixed} F, par MTN comme par Orange.':
      'Fees on earnings, on the sum received: {rate}% + {fixed} F, by MTN or Orange alike.',
  'Frais des gains, sur la somme reçue : {rate} % + {fixed} F par {operator}.':
      'Fees on earnings, on the sum received: {rate}% + {fixed} F by {operator}.',
  'Le crédit sert à payer tes courses sans aucun frais. Le retirer coûte, sur la somme reçue : {rate} % + {fixed} F, par MTN comme par Orange.':
      'Credit pays your rides with no fee at all. Withdrawing it costs, on the sum received: {rate}% + {fixed} F, by MTN or Orange alike.',
  'Le crédit sert à payer tes courses sans aucun frais. Le retirer coûte, sur la somme reçue : {rate} % + {fixed} F par {operator}.':
      'Credit pays your rides with no fee at all. Withdrawing it costs, on the sum received: {rate}% + {fixed} F by {operator}.',
  'Les frais de retrait viennent de changer. Rien n’est parti : touche « Retirer » pour voir la nouvelle somme.':
      'The withdrawal fees have just changed. Nothing was sent: tap “Withdraw” to see the new amount.',
  'Mon numéro de retrait':
      'My withdrawal number',
  'Celui enregistré dans Compte > Moyens de connexion.':
      'The one saved in Account > Sign-in methods.',
  'Cette somme est sous le minimum de retrait. Rien n’est parti : ton argent est toujours là.':
      'This sum is below the smallest withdrawal. Nothing left: your money is still here.',
  'Un retrait commence à {withdrawMin} F et cette poche contient {available} F.':
      'A withdrawal starts at {withdrawMin} F and this pocket holds {available} F.',
  'Écris la somme à retirer, entre {withdrawMin} et {withdrawMax} F.':
      'Enter the sum to withdraw, between {withdrawMin} and {withdrawMax} F.',
  'Le minimum est de {withdrawMin} F : écris une somme plus grande.':
      'The minimum is {withdrawMin} F: enter a larger sum.',
  'Le maximum est de {withdrawMax} F par retrait.':
      'The maximum is {withdrawMax} F per withdrawal.',
  'Cette poche contient {available} F : écris une somme plus petite.':
      'This pocket holds {available} F: enter a smaller sum.',
  'Numéro attendu : 9 chiffres commençant par 6.':
      'Number expected: 9 digits starting with 6.',
  'Tu fais partie de l’équipe Ouimoon. Demande au fondateur de retirer tes accès à l’administration, puis reviens ici.':
      'You are part of the Ouimoon team. Ask the founder to remove your administration access, then come back here.',
  'Une course est en cours, en recherche, ou pas encore réglée. Termine-la ou annule-la ; si elle est finie, réponds à « Es-tu bien arrivé ? » ou attends qu’elle soit réglée.':
      'A ride is under way, being searched for, or not settled yet. Finish or cancel it; if it is over, answer “Did you arrive?” or wait until it is settled.',
  'Tu as un voyage à venir, réservé ou publié, ou une place payée pas encore réglée. Annule-le, ou attends qu’il soit passé et réglé.':
      'You have an upcoming trip, booked or published, or a paid seat not settled yet. Cancel it, or wait until it has passed and is settled.',
  'Cette absence ne peut pas être déclarée ici : l’assistance Ouimoon règle cette place. Si la voiture n’est pas encore partie, touche d’abord « Démarrer le voyage ».':
      'This absence cannot be declared here: Ouimoon support settles this seat. If the car has not left yet, tap “Start the trip” first.',
  'Un paiement ou un retrait est en cours. Attends qu’il soit terminé (quelques minutes), puis reviens ici.':
      'A payment or a withdrawal is in progress. Wait until it is finished (a few minutes), then come back here.',
  'Ton solde Ouimoon est négatif : il doit d’abord revenir à zéro. Une recharge remet ton crédit à zéro ; si tu es chauffeur, tes prochaines courses remboursent tes gains. Le détail est dans « Mon argent ».':
      'Your Ouimoon balance is negative: it must first come back to zero. A top-up brings your credit back to zero; if you are a driver, your next rides pay back your earnings. The details are in “My money”.',
  'Il te reste {v1} sur ton compte. Retire-les d’abord depuis « Mon argent », puis reviens ici.':
      'You still have {v1} on your account. Withdraw it first from “My money”, then come back here.',
  'Ton compte n’a pas d’adresse e-mail pour recevoir le code de confirmation. Demande la fermeture à l’équipe Ouimoon ci-dessous.':
      'Your account has no e-mail address to receive the confirmation code. Ask the Ouimoon team below to close it.',
  'Ton solde a changé. Vérifie le nouveau montant, coche la case si tu y renonces, puis confirme de nouveau.':
      'Your balance has changed. Check the new amount, tick the box if you give it up, then confirm again.',
  'Saisis les 6 chiffres reçus par e-mail.':
      'Enter the 6 digits received by e-mail.',
  'Ton compte est fermé. Il sera supprimé pour de bon le {v1}. Tu changes d’avis ? Reconnecte-toi avant cette date : la suppression est annulée.':
      'Your account is closed. It will be deleted for good on {v1}. Changed your mind? Sign in again before that date: the deletion is cancelled.',
  'Ton compte est fermé : la session ne fonctionne plus. Pour annuler la suppression, reconnecte-toi dans les 30 jours.':
      'Your account is closed: the session no longer works. To cancel the deletion, sign in again within 30 days.',
  'Code incorrect ou expiré. Vérifie l’e-mail, ou demande un nouveau code.':
      'Wrong or expired code. Check the e-mail, or ask for a new code.',
  'L’envoi des e-mails ou le service est momentanément indisponible. Réessaie plus tard.':
      'Sending e-mails or the service is temporarily unavailable. Try again later.',
  'La réponse n’est pas arrivée. Réessaie.':
      'The answer did not arrive. Try again.',
  'La réponse n’est pas arrivée. Réessaie avec le même code : si ton compte est déjà fermé, tu seras simplement déconnecté.':
      'The answer did not arrive. Try again with the same code: if your account is already closed, you will simply be signed out.',
  'Cette action n’est pas possible maintenant. Réessaie.':
      'This action is not possible now. Try again.',
  'Supprimer mon compte':
      'Delete my account',
  'Ce qui se passe':
      'What happens',
  'Ton compte est fermé tout de suite : tu es déconnecté sur tous tes téléphones et tu ne reçois plus rien. Il est supprimé pour de bon dans {days} jours. Tu changes d’avis ? Reconnecte-toi avant : la suppression est annulée.':
      'Your account is closed at once: you are signed out on all your phones and you no longer receive anything. It is deleted for good in {days} days. Changed your mind? Sign in again before then: the deletion is cancelled.',
  'Ce qui est gardé':
      'What is kept',
  'Demander la fermeture à l’équipe':
      'Ask the team to close it',
  'Vérifier de nouveau':
      'Check again',
  'Je renonce à ces {v1}':
      'I give up these {v1}',
  'Recevoir le code par e-mail':
      'Get the code by e-mail',
  'Code reçu par e-mail':
      'Code received by e-mail',
  'Renvoyer un code':
      'Resend a code',
  'Tu ne reçois pas le code ?':
      'Not receiving the code?',
  'Demande sur mes données':
      'Request about my data',
  'Prix demandé':
      'Price asked',
  'brouillon':
      'draft',
  'envoyée à l’examen':
      'sent for review',
  'refusée':
      'refused',
  'approuvée':
      'approved',
  'reçue':
      'received',
  'encore valable':
      'still valid',
  'plus valable':
      'no longer valid',
  'La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans doublon.':
      'The answer did not arrive. Try again: the same request will be sent again, without duplicates.',
  'La réponse n’a pas pu être vérifiée. Vérifie le texte saisi puis réessaie.':
      'The answer could not be checked. Check the text you entered, then try again.',
  'Précision (facultatif)':
      'Details (optional)',
  'Demander mes données':
      'Request my data',
  'Voir plus':
      'See more',
  'Identifiant de ton compte':
      'Your account ID',
  'Copier l’identifiant':
      'Copy the ID',
  'Identifiant copié.':
      'ID copied.',
  'Tu as reçu {v1}\u00a0F de bonus sur {rides}.':
      'You received {v1} F in bonuses for {rides}.',
  'dans {rest}\u202fmin':
      'in {rest} min',
  'dans {hours}\u202fh':
      'in {hours} h',
  'Les bonus d’une journée sont validés {validationHours}\u202fh après chaque course s’il n’y a pas de réclamation, puis versés tous ensemble le lendemain à 4\u202fh (heure de Douala). Après une réclamation suite à un incident, un bonus peut être annulé.':
      'A day’s bonuses are confirmed {validationHours} h after each ride if there is no complaint, then paid all together the next day at 4 am (Douala time). After a complaint following an incident, a bonus can be cancelled.',
  'Parrain enregistré.':
      'Referrer saved.',
  'C’est ton propre code : tu ne peux pas être ton propre parrain.':
      'This is your own code: you cannot be your own referrer.',
  'Ce code n’est pas reconnu. Vérifie-le auprès de la personne qui te l’a donné.':
      'This code is not recognised. Check it with the person who gave it to you.',
  'Un parrain ou un prospecteur est déjà enregistré pour ton compte. Pour une erreur, contacte l’assistance Ouimoon.':
      'A referrer or an agent is already saved for your account. For a mistake, contact Ouimoon support.',
  'Cette personne est déjà ton filleul : vous ne pouvez pas vous parrainer l’un l’autre.':
      'This person is already someone you referred: you cannot refer each other.',
  'Le parrain ne peut plus être ajouté : il se choisit avant ta première course ou ton premier voyage.':
      'The referrer can no longer be added: it is chosen before your first ride or trip.',
  'Trop de codes non reconnus. Réessaie dans 24 heures.':
      'Too many unrecognised codes. Try again in 24 hours.',
  'La réponse n’est pas arrivée. Réessaie : le même code ne crée pas de doublon.':
      'The answer did not arrive. Try again: the same code does not create a duplicate.',
  'WhatsApp n’a pas pu s’ouvrir : copie ton code.':
      'WhatsApp could not open: copy your code.',
  'Code copié.':
      'Code copied.',
  'Mon code':
      'My code',
  'Partager sur WhatsApp':
      'Share on WhatsApp',
  'Copier mon code':
      'Copy my code',
  'Copier mon lien d’inscription':
      'Copy my sign-up link',
  'Lien copié.':
      'Link copied.',
  'Ton lien ouvre directement l’inscription, avec ton code déjà rempli.':
      'Your link opens the sign-up directly, with your code already filled in.',
  'Chaque course en ville payée et terminée par la personne parrainée te donne un bonus, pendant 12 mois. Ses voyages entre villes n’en donnent pas, et l’inscription seule ne donne rien.':
      'Every paid and finished ride in town by the referred person gives you a bonus, for 12 months. Their trips between towns give none, and signing up alone gives nothing.',
  'Le parrainage est momentanément indisponible. Réessaie plus tard.':
      'Referral is temporarily unavailable. Try again later.',
  'Mon parrain':
      'My referrer',
  'Code qu’on t’a donné':
      'The code you were given',
  'Le code de ton prospecteur Ouimoon est déjà dans la case. Il ne change rien à tes prix, et avec lui tu n’as pas de parrain.':
      'The code of your Ouimoon agent is already in the box. It changes nothing in your fares, and with it you have no referrer.',
  'Code de mon parrain':
      'My referrer’s code',
  'Ouimoon roule partout au Cameroun et dans le Nord de la France. Choisis un départ et une arrivée dans la même région.':
      'Ouimoon runs everywhere in Cameroon and in the Nord in France. Choose a pickup and a destination in the same region.',
  'Aucune route praticable entre ces deux points. Choisis-en d’autres.':
      'No drivable road between these two points. Choose others.',
  'Trop loin pour une course en ville : 60\u00a0km de route au plus, d’une ville à l’autre aussi. Au-delà, regarde les Voyages.':
      'Too far for a ride in town: 60 km of road at most, from one city to another too. Beyond that, look at Trips.',
  'Ce prix a expiré. Redemande le prix.':
      'This price has expired. Ask for the price again.',
  'Cette course ne peut plus être modifiée.':
      'This ride can no longer be changed.',
  'Cette course n’existe plus.':
      'This ride no longer exists.',
  'Demande refusée : vérifie le départ, l’arrivée et le nombre de personnes.':
      'Request refused: check the pickup, the destination and the number of people.',
  'Chauffeur trouvé : paie pour confirmer':
      'Driver found: pay to confirm',
  'Ton chauffeur arrive':
      'Your driver is coming',
  'Ton chauffeur est là':
      'Your driver is here',
  'Tu es à bord. Bonne route !':
      'You are on board. Have a good trip!',
  'Course terminée. Merci d’avoir voyagé avec Ouimoon.':
      'Ride finished. Thank you for travelling with Ouimoon.',
  'Course annulée.':
      'Ride cancelled.',
  'Le chauffeur a annulé : la course est remboursée.':
      'The driver cancelled: the ride is refunded.',
  'Le chauffeur ne t’a pas trouvé au départ.':
      'The driver did not find you at pickup.',
  'Le délai de paiement est passé : la course est annulée.':
      'The payment time has passed: the ride is cancelled.',
  'Départ':
      'Pickup',
  'Arrivée':
      'Destination',
  'Ton chauffeur':
      'Your driver',
  'Ton client':
      'Your client',
  'Client possible':
      'Possible client',
  'Changer l’adresse : {name}':
      'Change the address: {name}',
  'Retirer {name}':
      'Remove {name}',
  'Payer la course':
      'Pay for the ride',
  'Ouimoon est autorisé, mais ton téléphone ne donne pas encore ta position. Réessaie dans un instant, près d’une fenêtre, ou écris le lieu de départ.':
      'Ouimoon is allowed, but your phone does not give your position yet. Try again in a moment, near a window, or type your pickup.',
  'Recherche de ta position…': 'Finding your position…',
  'Position introuvable : autorise la localisation, ou écris le lieu de départ.':
      'Location not found: allow location, or write the pickup place.',
  'Service momentanément indisponible':
      'Service temporarily unavailable',
  'Pas de connexion':
      'No connection',
  'Réessaie dans un instant.':
      'Try again in a moment.',
  'Vérifie ton réseau.':
      'Check your network.',
  'Une personne':
      'One person',
  'Enregistrer comme Maison':
      'Save as Home',
  'Enregistrer comme Travail':
      'Save as Work',
  'Départ : {pickup}. Changer le départ':
      'Pickup: {pickup}. Change the pickup',
  'Où vas-tu ?':
      'Where are you going?',
  'Pour vous':
      'For you',
  'Partagé':
      'Shared',
  'Voyages entre les villes':
      'Trips between cities',
  'Voyager entre les villes':
      'Travel between cities',
  'Réserve ta place pour un voyage entre deux villes.':
      'Book your seat for a trip between two cities.',
  'Adresse de ta maison':
      'Your home address',
  'Adresse de ton travail':
      'Your work address',
  'Gardée sur ce téléphone seulement. Tu pourras la changer ou la retirer.':
      'Kept on this phone only. You can change it or remove it.',
  'Pour moi':
      'For me',
  'D’où pars-tu ?':
      'Where are you leaving from?',
  'Chercher l’adresse':
      'Search for the address',
  'Ma position':
      'My location',
  'Enregistrer ce lieu':
      'Save this place',
  'Adresse enregistrée':
      'Saved address',
  'Choisir sur la carte':
      'Choose on the map',
  'Ajouter {name}':
      'Add {name}',
  'Modifier {name}':
      'Edit {name}',
  'Indique l’adresse':
      'Enter the address',
  'Indique ton départ':
      'Enter your pickup',
  'Indique ta destination':
      'Enter your destination',
  'Fais glisser la carte pour déplacer le repère':
      'Drag the map to move the pin',
  'Confirmer l’adresse':
      'Confirm the address',
  'Confirmer le départ':
      'Confirm the pickup',
  'Confirmer la destination':
      'Confirm the destination',
  'Changer le trajet':
      'Change the route',
  'une place':
      'one seat',
  'Personnes':
      'People',
  'une personne':
      'one person',
  'voiture entière':
      'whole car',
  'Commander · {totalXaf} F':
      'Order · {totalXaf} F',
  'Recherche d’un chauffeur proche…':
      'Looking for a nearby driver…',
  'Aucun chauffeur disponible pour l’instant.':
      'No driver available for now.',
  'Recherche annulée.':
      'Search cancelled.',
  'Recherche en cours':
      'Searching',
  'VIP · voiture entière':
      'VIP · whole car',
  'Tu peux verrouiller ton téléphone : on te prévient dès qu’un chauffeur accepte.':
      'You can lock your phone: we’ll let you know as soon as a driver accepts.',
  'On peut te prévenir dès qu’un chauffeur accepte, même téléphone verrouillé.':
      'We can let you know as soon as a driver accepts, even with your phone locked.',
  'Garde Ouimoon ouvert : dès qu’un chauffeur accepte, tu as 3 minutes pour payer.':
      'Keep Ouimoon open: once a driver accepts, you have 3 minutes to pay.',
  'Me prévenir':
      'Notify me',
  'Annuler la recherche':
      'Cancel the search',
  'Chercher encore':
      'Search again',
  'Nouvelle course':
      'New ride',
  'Ton code à donner au chauffeur':
      'Your code to give the driver',
  'Payer {toPayXaf} F':
      'Pay {toPayXaf} F',
  'Annuler la course':
      'Cancel the ride',
  'Repère au centre de la carte':
      'Pin at the centre of the map',
  'Seul un chauffeur approuvé, avec un accès actif, peut recevoir des courses.':
      'Only an approved driver, with active access, can receive rides.',
  'Cette proposition a expiré.':
      'This offer has expired.',
  'Ta voiture n’a plus de place pour ce client, ou cette étape n’est pas possible maintenant.':
      'Your car has no more room for this client, or this step is not possible now.',
  'Le client n’a pas encore payé : attends la confirmation du paiement.':
      'The client has not paid yet: wait for the payment confirmation.',
  'Ce code ne correspond pas : demande au client le code affiché sur son téléphone.':
      'This code does not match: ask the client for the code shown on their phone.',
  'Le client peut être déclaré absent seulement après 5 minutes d’attente.':
      'The client can only be reported absent after 5 minutes of waiting.',
  'Course acceptée : le client a 3 minutes pour payer.':
      'Ride accepted: the client has 3 minutes to pay.',
  'Course payée : rends-toi au point de départ.':
      'Ride paid: go to the pickup point.',
  'Tu es au départ : demande le code au client pour le faire monter.':
      'You are at pickup: ask the client for the code to let them in.',
  'Client à bord : conduis-le à l’arrivée.':
      'Client on board: drive them to the destination.',
  'Course terminée : ta part est dans tes gains.':
      'Ride finished: your share is in your earnings.',
  'Le client a annulé la course.':
      'The client cancelled the ride.',
  'Course annulée : le client est remboursé.':
      'Ride cancelled: the client is refunded.',
  'Client absent : la course est close et le client remboursé.':
      'Client absent: the ride is closed and the client refunded.',
  'Le client n’a pas payé à temps : la course est annulée.':
      'The client did not pay in time: the ride is cancelled.',
  'Ta position est introuvable : écris où tu es, ou touche la carte.':
      'Your location cannot be found: write where you are, or tap the map.',
  'Ton trajet':
      'Your route',
  'Jusqu’à ton client':
      'To your client',
  'Client qui attend ta réponse':
      'Client waiting for your answer',
  'Client hors de ton chemin':
      'Client off your route',
  'Ton trajet avec tes clients':
      'Your route with your clients',
  'Le code du client a 6 chiffres.':
      'The client’s code has 6 digits.',
  'moins d’une minute':
      'less than a minute',
  'Sans direction':
      'No direction',
  'Aller chercher {who}':
      'Pick up {who}',
  'Tu es au départ : demande le code à {who}':
      'You are at pickup: ask {who} for the code',
  'Déposer {who}':
      'Drop off {who}',
  'Course {v1} sur {count}':
      'Ride {v1} of {count}',
  'Je suis arrivé au départ':
      'I have arrived at pickup',
  'Code du client (6 chiffres)':
      'Client’s code (6 digits)',
  'Faire monter le client':
      'Let the client in',
  'Client absent (après 5 min)':
      'Client absent (after 5 min)',
  'Terminer la course':
      'Finish the ride',
  'Annuler cette course (client remboursé)':
      'Cancel this ride (client refunded)',
  'Annuler cette course ?':
      'Cancel this ride?',
  'Le client est prévenu. S’il a déjà payé, il est remboursé en entier. Tu ne pourras pas revenir en arrière.':
      'The client is told. If they have already paid, they are refunded in full. You cannot undo this.',
  'Déclarer ce client absent ?':
      'Report this client absent?',
  'Il est prévenu et remboursé en entier. Tu ne gagnes rien sur cette course et tu ne pourras pas revenir en arrière.':
      'They are told and refunded in full. You earn nothing on this ride and you cannot undo this.',
  'Tu gagnes {driverXaf} F':
      'You earn {driverXaf} F',
  'Client à {v1} de route':
      'Client {v1} away by road',
  'Détour sur ton chemin : {v1}':
      'Detour on your route: {v1}',
  'Refuser':
      'Decline',
  'Accepter':
      'Accept',
  'Ignorer':
      'Ignore',
  'Prendre':
      'Take',
  'Point choisi sur la carte':
      'Point chosen on the map',
  'En ligne':
      'Online',
  'Hors ligne':
      'Offline',
  '{text} : clients dans ton sens':
      '{text}: clients going your way',
  'En route vers {text} : clients dans ton sens':
      'On the way to {text}: clients going your way',
  'Position envoyée à {v1}':
      'Location sent at {v1}',
  'Passer en ligne':
      'Go online',
  'Où es-tu ?':
      'Where are you?',
  'Où vas-tu ? (facultatif)':
      'Destination (optional)',
  'Avec une direction, tu reçois les clients proches qui vont dans ton sens.':
      'With a direction, you receive nearby clients who are going your way.',
  'Hors de ton chemin · glisse à droite pour prendre, à gauche pour ignorer':
      'Off your route · swipe right to take, left to ignore',
  'Démarrer le trajet':
      'Start the route',
  'En attente d’un autre client sur ton chemin…':
      'Waiting for another client on your route…',
  'En attente d’une course…':
      'Waiting for a ride…',
  'Passer hors ligne':
      'Go offline',
  '{left} secondes pour répondre':
      '{left} seconds to answer',
  'Ta position n’est pas disponible. Autorise la localisation, ou écris ton point de départ.':
      'Your location is not available. Allow location, or write your pickup point.',
  'Beaucoup de recherches en peu de temps. Crée ton compte pour continuer : c’est rapide.':
      'Many searches in a short time. Create your account to go on: it’s quick.',
  'Prix d’une course':
      'Price of a ride',
  'Sans compte : le prix exact de ton trajet, calculé par Ouimoon.':
      'Without an account: the exact price of your journey, calculated by Ouimoon.',
  'Utiliser ma position':
      'Use my location',
  'Destination':
      'Destination',
  'Une personne de moins':
      'One person fewer',
  'Une personne de plus':
      'One person more',
  'Tu partages la voiture sur le trajet.':
      'You share the car on the journey.',
  'Moins cher pour ton groupe':
      'Cheaper for your group',
  'groupe de {n} au plus':
      'group of {n} at most',
  '{n} places au plus':
      '{n} seats at most',
  'En VIP seulement':
      'VIP only',
  'Le partagé prend {n} personnes au plus.':
      'A shared ride takes {n} people at most.',
  'Moins cher pour ton groupe, {n} personnes au plus.':
      'Cheaper for your group, {n} people at most.',
  'Rien que pour toi, ou un groupe de {n} au plus.':
      'Just for you, or a group of {n} at most.',
  'Rien que pour ton groupe, {n} personnes au plus.':
      'Just for your group, {n} people at most.',
  'Même prix avec un taxi ou un particulier. Il est confirmé au moment de commander.':
      'Same price with a taxi or a private driver. It is confirmed when you order.',
  'Commander : créer mon compte':
      'Order: create my account',
  'Aujourd’hui':
      'Today',
  'Seul un chauffeur approuvé, avec ses pièces valables, peut publier un voyage.':
      'Only an approved driver, with valid documents, can publish a trip.',
  'Il ne reste plus assez de places sur ce trajet.':
      'There are not enough seats left on this journey.',
  'Tu ne peux pas réserver ton propre voyage.':
      'You cannot book your own trip.',
  'Ce départ est déjà passé.':
      'This departure has already passed.',
  'Ton véhicule approuvé ne propose pas autant de places.':
      'Your approved vehicle does not offer that many seats.',
  'Ce code ne correspond à aucun passager de ce voyage.':
      'This code does not match any passenger on this trip.',
  'Cette réservation n’est pas encore payée : le passager ne peut pas embarquer.':
      'This booking is not paid yet: the passenger cannot board.',
  'Un passager ne peut être déclaré absent que 10 min après l’heure prévue à son arrêt.':
      'A passenger can only be marked absent 10 min after the planned time at their stop.',
  'Trop de codes erronés : l’embarquement de ce voyage est bloqué. Contacte l’assistance Ouimoon.':
      'Too many wrong codes: boarding for this trip is blocked. Contact Ouimoon support.',
  'Ce voyage n’est plus disponible.':
      'This trip is no longer available.',
  'Les voyages sont momentanément indisponibles. Réessaie plus tard.':
      'Trips are temporarily unavailable. Try again later.',
  'Demande refusée : vérifie les informations saisies.':
      'Request refused: check the details you entered.',
  'Demande publiée. Aucun chauffeur ne fait encore ce trajet : on te prévient dès qu’un voyage y répond.':
      'Request published. No driver makes this journey yet: we will tell you as soon as a trip matches it.',
  'Demande annulée.':
      'Request cancelled.',
  'Réservation enregistrée : {totalXaf} F. Tes places sont gardées 3 minutes : paie maintenant.':
      'Booking saved: {totalXaf} F. Your seats are held for 3 minutes: pay now.',
  'Payer mes places':
      'Pay for my seats',
  'Places payées : ton code d’embarquement est actif.':
      'Seats paid: your boarding code is active.',
  'Réservation annulée.':
      'Booking cancelled.',
  'Réservation annulée : {refundXaf} F sont revenus dans ton crédit Ouimoon (frais {feePercent} %).':
      'Booking cancelled: {refundXaf} F came back to your Ouimoon credit (fee {feePercent}%).',
  'Voyage annulé : chaque passager est remboursé en entier.':
      'Trip cancelled: each passenger is refunded in full.',
  'Voyage publié.':
      'Trip published.',
  'Mes réservations':
      'My bookings',
  'Mes voyages':
      'My trips',
  'Publier un voyage':
      'Publish a trip',
  'Voyage d’une ville à l’autre, place par place':
      'Travel from one city to another, seat by seat',
  'Tous':
      'All',
  'Aucun voyage à venir pour l’instant.':
      'No upcoming trips for now.',
  'Voir les voyages':
      'See trips',
  'Entre les villes les plus proches':
      'Between the nearest towns',
  'Voyage de {from} à {to}':
      'Trip from {from} to {to}',
  'Recherche des départs…':
      'Looking for departures…',
  'Prochain départ : {day}, {time} · {price} F la place':
      'Next departure: {day}, {time} · {price} F per seat',
  'Les départs publiés sont complets. Tu peux publier ta demande.':
      'The published departures are full. You can publish your request.',
  'Les départs publiés sont complets.':
      'The published departures are full.',
  'Aucun départ publié pour l’instant. Tu peux publier ta demande.':
      'No departure published yet. You can publish your request.',
  'Aucun départ publié pour l’instant.':
      'No departure published yet.',
  'Les départs sont dans Voyages.':
      'Departures are in Trips.',
  'Aucun voyage pour cette recherche.':
      'No trips for this search.',
  'Personne ne fait encore ce voyage ?':
      'Nobody makes this trip yet?',
  'Pas de voyage qui te convient ?':
      'No trip that suits you?',
  'Publie ta demande : les chauffeurs qui font ce trajet sont prévenus, et toi aussi dès qu’un voyage y répond.':
      'Publish your request: drivers making this journey are told, and so are you as soon as a trip matches it.',
  'Publier une demande':
      'Publish a request',
  'Mes demandes':
      'My requests',
  'Aucune réservation.':
      'No bookings.',
  'Payer':
      'Pay',
  'Signaler':
      'Report',
  'Aucun incident.':
      'No incidents.',
  'Annuler cette réservation ?':
      'Cancel this booking?',
  'Gratuit jusqu’à 12 h avant le départ. Ensuite, 15 % du prix sont retenus, et 30 % à moins de 3 h.':
      'Free up to 12 h before departure. After that, 15% of the price is kept, and 30% under 3 h.',
  'Si le chauffeur n’a pas démarré 1 h après l’heure prévue, tout t’est rendu.':
      'If the driver has not started 1 h after the planned time, you get everything back.',
  'Le voyage a commencé : cette réservation ne s’annule plus. En cas de problème, touche « Signaler ».':
      'The trip has started: this booking can no longer be cancelled. If there is a problem, tap “Report”.',
  'Garder':
      'Keep',
  'Annuler la réservation':
      'Cancel the booking',
  'Annuler ce voyage ?':
      'Cancel this trip?',
  'Chaque passager pas encore monté est prévenu et remboursé en entier. Tu ne pourras pas revenir en arrière.':
      'Each passenger not yet on board is told and refunded in full. You cannot undo this.',
  'Annuler le voyage':
      'Cancel the trip',
  'Aucun abonnement n’est demandé pour les voyages. Ouimoon garde 10 % du prix ; tu es payé à l’embarquement.':
      'No subscription is needed for trips. Ouimoon keeps 10% of the price; you are paid at boarding.',
  'Tu n’as publié aucun voyage.':
      'You have not published any trips.',
  'Passagers':
      'Passengers',
  'expirée (non payée)':
      'expired (not paid)',
  'confirmée':
      'confirmed',
  'embarqué':
      'boarded',
  'arrivé':
      'arrived',
  'annulée par toi':
      'cancelled by you',
  'annulée par le chauffeur':
      'cancelled by the driver',
  'absent au départ':
      'absent at departure',
  '{v1} · départ {v2} · arrivée vers {v3} · trajet {v4}':
      '{v1} · departure {v2} · arrival around {v3} · trip {v4}',
  'Temps de trajet : {v1}': 'Trip time: {v1}',
  'Arrêts : {v1}':
      'Stops: {v1}',
  'Je monte à':
      'I get on at',
  'Je descends à':
      'I get off at',
  'Places':
      'Seats',
  'Moins':
      'Fewer',
  'Plus':
      'More',
  'Plus de place sur ce trajet.':
      'No more seats on this journey.',
  'Total : {v1} F ({price} F la place).':
      'Total: {v1} F ({price} F per seat).',
  'Réserver · {v1} F':
      'Book · {v1} F',
  'Les chauffeurs qui font ce trajet reçoivent ta demande. Ils fixent eux-mêmes le prix quand ils publient leur voyage.':
      'Drivers making this journey receive your request. They set the price themselves when they publish their trip.',
  'Ville de départ':
      'Departure city',
  'Ville d’arrivée':
      'Arrival city',
  'Choisis deux villes différentes.':
      'Choose two different cities.',
  'Jour':
      'Day',
  'Autre jour':
      'Another day',
  'Publier ma demande':
      'Publish my request',
  'Ta demande reste visible jusqu’au jour du voyage. Tu peux l’annuler à tout moment.':
      'Your request stays visible until the day of the trip. You can cancel it at any time.',
  'Chaque prix va de 1 à 10 000 F la place.':
      'Each price goes from 1 to 10,000 F per seat.',
  'arrêt {v1}':
      'stop {v1}',
  'Lieu de départ':
      'Departure place',
  'Lieu d’arrivée':
      'Arrival place',
  'Escale {i}':
      'Stop {i}',
  'Date et heure à choisir':
      'Date and time to choose',
  'Ajouter une escale':
      'Add a stop',
  'Places proposées':
      'Seats offered',
  'Prix par place (10 000 F au plus)':
      'Price per seat (10,000 F at most)',
  '{v1} – {v2} (F)':
      '{v1} – {v2} (F)',
  'Publier':
      'Publish',
  'Passager déclaré absent : 30 % retenus, {driverXaf} F pour toi, le reste lui est remboursé.':
      'Passenger reported absent: 30% kept, {driverXaf} F for you, the rest is refunded to them.',
  'Déclarer ce passager absent ?':
      'Report this passenger absent?',
  'Attends-le au rendez-vous 10 min après l’heure prévue, voyage démarré et position allumée : Ouimoon le vérifie. 30 % du prix sont retenus et le reste lui est remboursé. Il peut contester pendant 48 h. Ensuite, tu ne pourras plus le faire monter.':
      'Wait at the meeting place until 10 min after the planned time, with the trip started and your location on: Ouimoon checks it. 30% of the price is kept and the rest goes back to the passenger, who has 48 h to dispute it. After that, you can no longer board them.',
  'Déclarer absent':
      'Report absent',
  'Code du passager':
      'Passenger’s code',
  'Embarquer':
      'Board',
  'Aucun passager pour l’instant.':
      'No passengers yet.',
  'En attente de paiement':
      'Waiting for payment',
  'Payé, à embarquer':
      'Paid, to board',
  'Absent · {driverXaf} F pour toi':
      'Absent · {driverXaf} F for you',
  'Embarqué · {driverXaf} F pour toi':
      'Boarded · {driverXaf} F for you',
  'Absent':
      'Absent',
  // Every other screen of both apps.
  'À remplir.':
      'To fill in.',
  'Ta connexion doit d’abord être confirmée sur la page de connexion.':
      'Your sign-in must first be confirmed on the sign-in page.',
  'Aucun dossier ouvert. Choisis la catégorie demandée :':
      'No application open. Choose the category you are applying for:',
  'Un agent demande une correction : {reason}':
      'An agent is asking for a correction: {reason}',
  'voir les pièces':
      'see the documents',
  'L’état des photos ou des pièces n’a pas pu être lu.':
      'The status of the photos or documents could not be read.',
  '{decision} – motif : {reason}':
      '{decision} – reason: {reason}',
  'À refaire : {reason}':
      'To redo: {reason}',
  'l’équipe n’a pas pu vérifier ton identité.':
      'the team could not verify your identity.',
  'Un nouveau dossier taxi est examiné par un agent. Ton profil actuel reste actif pendant ce temps.':
      'A new taxi application is being reviewed by an agent. Your current profile stays active meanwhile.',
  'Un nouveau dossier particulier est examiné par un agent. Ton profil actuel reste actif pendant ce temps.':
      'A new private driver application is being reviewed by an agent. Your current profile stays active meanwhile.',
  'Conduis avec Ouimoon':
      'Drive with Ouimoon',
  'Changer de situation : devenir particulier':
      'Change situation: become a private driver',
  'Changer de situation : devenir taxi':
      'Change situation: become a taxi',
  '{day} {month} {year} à {time}':
      '{day} {month} {year} at {time}',
  'Tes courses et tes voyages apparaîtront ici.':
      'Your rides and trips will appear here.',
  'Chauffeur taxi · {state}':
      'Taxi driver · {state}',
  'Chauffeur particulier · {state}':
      'Private driver · {state}',
  'Mot de passe':
      'Password',
  '{seconds} secondes · {size} Mo. Envoie-la si ton visage et ta carte étaient bien visibles ; sinon, refais-la.':
      '{seconds} seconds · {size} MB. Send it if your face and your card were clearly visible; otherwise, record it again.',
  'Pour te connecter aussi avec ton adresse, choisis un mot de passe : « Mot de passe oublié ? » sur l’écran de connexion t’envoie un code.':
      'To also sign in with your address, choose a password: “Forgot password?” on the sign-in screen sends you a code.',
  'Tu pourras ensuite ouvrir ce compte avec Google, sans mot de passe.':
      'You can then open this account with Google, without a password.',
  'Une demande enregistrée attend une reprise. Son résultat doit être connu avant toute nouvelle modification.':
      'A saved request is waiting to be resumed. Its result must be known before any new change.',
  '{day} {month} à {hour}':
      '{day} {month} at {hour}',
  '1er':
      '1',
  'Je sais qu’un faux signalement peut entraîner une revue de mon compte.':
      'I know that a false report can lead to a review of my account.',
  'Tu as déjà contesté 3 paiements en 30 jours.':
      'You have already disputed 3 payments in 30 days.',
  'Réessaie plus tard.':
      'Try again later.',
  'Tu as déjà envoyé 10 signalements en 24\u202fh.':
      'You have already sent 10 reports in 24 h.',
  'Le paiement de ce trajet a reçu une décision définitive : il ne peut plus être contesté. Tu peux encore signaler un autre problème.':
      'The payment for this journey has received a final decision: it can no longer be disputed. You can still report another problem.',
  'Le paiement de ce trajet a déjà reçu une décision définitive : il ne peut plus être contesté. Tu peux encore signaler un autre problème (objet oublié, comportement, sécurité), ou écrire au support par e-mail.':
      'The payment for this journey has already received a final decision: it can no longer be disputed. You can still report another problem (lost item, behaviour, safety), or write to support by e-mail.',
  'Tu as déjà signalé un problème sur ce trajet : ce nouveau message n’a pas été envoyé. Pour compléter ton signalement, réponds dans son suivi.':
      'You have already reported a problem on this journey: this new message was not sent. To add to your report, reply in its follow-up.',
  'Tu as déjà contesté le paiement de ce trajet : cette nouvelle contestation n’a pas été envoyée. Retrouve la première dans le suivi ci-dessous.':
      'You have already disputed the payment for this journey: this new dispute was not sent. Find the first one in the follow-up below.',
  '{who} – décision : {decision}':
      '{who} – decision: {decision}',
  '{who} : {text}':
      '{who}: {text}',
  'décision définitive':
      'final decision',
  'en examen':
      'under review',
  'décidé':
      'decided',
  'contesté':
      'disputed',
  'Des chauffeurs près de toi, des places libres sur tes trajets, la pluie qui arrive : Ouimoon te fait signe, quelques fois par jour et jamais la nuit. Tu peux l’arrêter à tout moment dans Compte, Notifications.':
      'Drivers near you, free seats on your routes, rain on the way: Ouimoon lets you know, a few times a day and never at night. You can stop it at any time in Account, Notifications.',
  'Les offres de lancement Ouimoon':
      'Ouimoon launch offers',
  'Tes offres n’ont pas pu être chargées. Vérifie ta connexion puis réessaie.':
      'Your offers could not be loaded. Check your connection and try again.',
  'Mon crédit Ouimoon':
      'My Ouimoon credit',
  'Mon crédit Ouimoon ({creditXaf} F)':
      'My Ouimoon credit ({creditXaf} F)',
  'Un paiement était déjà en cours pour ce service ({operator}) : c’est lui qui continue, rien de plus ne sera pris.':
      'A payment was already in progress for this service ({operator}): that one continues, nothing more will be taken.',
  'Sans ton nom ni ton adresse e-mail : les paiements et les écritures comptables, tes courses et tes voyages (dates, lieux de départ et d’arrivée) et les messages de tes signalements. Si tu es chauffeur, ton dossier chauffeur (pièces et photos) reste dans un espace privé et n’est plus utilisé.':
      'Without your name or your e-mail address: payments and accounting records, your rides and trips (dates, pickup and arrival places) and the messages of your reports. If you are a driver, your driver application (documents and photos) stays in a private space and is no longer used.',
  'Demande envoyée à l’équipe Ouimoon. Ton compte sera fermé dès qu’elle l’aura traitée.':
      'Request sent to the Ouimoon team. Your account will be closed as soon as they have handled it.',
  'Il te reste {left} ({detail}). Si « Mon argent » te permet encore de les retirer, fais-le d’abord. Sinon, pour supprimer ton compte, tu dois y renoncer.':
      'You still have {left} ({detail}). If “My money” still lets you withdraw it, do so first. Otherwise, to delete your account, you must give it up.',
  'crédit {v1}':
      'credit {v1}',
  'gains {v1}':
      'earnings {v1}',
  'Un code à 6 chiffres vient d’être envoyé à l’adresse e-mail de ton compte. Il est valable 15 minutes.':
      'A 6-digit code has just been sent to your account’s e-mail address. It is valid for 15 minutes.',
  'Demande envoyée à l’équipe Ouimoon. Elle te répond à l’adresse de ton compte, puis ferme le compte.':
      'Request sent to the Ouimoon team. They will answer you at your account’s address, then close the account.',
  '{day} {month} à {time}':
      '{day} {month} at {time}',
  'Tu peux demander une copie de tes données : Ouimoon te répondra après examen. Tu peux aussi supprimer ton compte.':
      'You can ask for a copy of your data: Ouimoon will answer you after review. You can also delete your account.',
  'Demande d’accès reçue. Rien n’a encore été supprimé.':
      'Access request received. Nothing has been deleted yet.',
  'Demande de suppression reçue. Rien n’a encore été supprimé.':
      'Deletion request received. Nothing has been deleted yet.',
  'Une demande d’accès est déjà en cours : elle est conservée.':
      'An access request is already in progress: it is kept.',
  'Une demande de suppression est déjà en cours : elle est conservée.':
      'A deletion request is already in progress: it is kept.',
  'une course':
      'one ride',
  '{count} courses':
      '{count} rides',
  'dans {hours}\u202fh\u202f{rest}':
      'in {hours} h {rest}',
  'En attente : {v1} F – versé à 4 h si tout est en ordre.':
      'Pending: {v1} F – paid at 4 am if everything is in order.',
  'En attente : {v1} F – versé à 4 h ({left}) si tout est en ordre.':
      'Pending: {v1} F – paid at 4 am ({left}) if everything is in order.',
  'Fais découvrir Ouimoon à tes proches':
      'Introduce Ouimoon to your friends and family',
  'Ton code n’a pas pu être chargé. Vérifie ta connexion puis réessaie.':
      'Your code could not be loaded. Check your connection and try again.',
  'Un parrain est enregistré pour ton compte. Il ne peut pas être changé librement.':
      'A referrer is saved for your account. It cannot be changed freely.',
  'Point sur la carte':
      'Point on the map',
  'Choisis ton départ':
      'Choose your pickup',
  'Partagé · une place':
      'Shared · one seat',
  'Partagé · {count} places':
      'Shared · {count} seats',
  '{priceXaf} F · offre Ouimoon −{discountXaf} F · tu paies {toPayXaf} F':
      '{priceXaf} F · Ouimoon offer −{discountXaf} F · you pay {toPayXaf} F',
  'le client':
      'the client',
  '{mode} · tu gagnes {driverXaf} F':
      '{mode} · you earn {driverXaf} F',
  '{mode} · aucun gain':
      '{mode} · no earnings',
  'Nouvelle course · VIP':
      'New ride · VIP',
  '{km} km de route':
      '{km} km of road',
  'lun.':
      'Mon',
  'mar.':
      'Tue',
  'mer.':
      'Wed',
  'jeu.':
      'Thu',
  'ven.':
      'Fri',
  'sam.':
      'Sat',
  'dim.':
      'Sun',
  'Demain':
      'Tomorrow',
  'Cette liste n’a pas pu être lue. Vérifie ta connexion puis réessaie.':
      'This list could not be read. Check your connection and try again.',
  'Tu pourras publier tes voyages dès que ton dossier chauffeur sera accepté. Complète-le depuis l’onglet Conduire.':
      'You can publish your trips once your driver application is accepted. Complete it from the Drive tab.',
  'en attente d’un chauffeur':
      'waiting for a driver',
  'Embarquement prévu {when}':
      'Boarding planned {when}',
  ' · remboursé {refundXaf} F (frais {feePercent} %)':
      ' · refunded {refundXaf} F (fee {feePercent}%)',
  'Code d’embarquement : {code} – à donner au chauffeur au départ, à personne d’autre.':
      'Boarding code: {code} – to give to the driver at departure, to nobody else.',
  'publié':
      'published',
  'annulé':
      'cancelled',
  'Choisir – départ':
      'Choose – departure',
  'Position actuelle': 'Current location',
  'Clair': 'Light',
  'Sombre': 'Dark',
  'Cameroun': 'Cameroon',
  'Taxi': 'Taxi',
  'Particulier': 'Private driver',
  'Prix': 'Price',
  'Commencer': 'Start',
  'Maison': 'Home',
  'Travail': 'Work',
  'Offres': 'Offers',
  '{name} : {place}': '{name}: {place}',
  'Commander': 'Order',
  'actif': 'active',
  'gains': 'earnings',
  'crédit': 'credit',
  // Driver guide: taxi and private guides, progress and direct actions (9 December 2026).
  'Validé':
      'Done',
  'À faire maintenant':
      'To do now',
  'Indiqué comme manquant à l’envoi':
      'Marked as missing when sent',
  'Disponible une fois ton dossier approuvé.':
      'Available once your file is approved.',
  'Ouvrir mon dossier particulier':
      'Open my private driver file',
  'Ouvrir mon dossier taxi':
      'Open my taxi file',
  'Décrire mon véhicule':
      'Describe my vehicle',
  'Prendre les photos':
      'Take the photos',
  'Ajouter mes pièces':
      'Add my documents',
  'Faire ma vidéo':
      'Record my video',
  'Corriger mon dossier':
      'Correct my file',
  'Ouvrir mes voyages':
      'Open my trips',
  'Ouvrir Mon argent':
      'Open My money',
  'Ta progression n’a pas pu être lue. Vérifie ta connexion puis réessaie.':
      'Your progress could not be read. Check your connection, then try again.',
  'Prochaine étape : {v1}':
      'Next step: {v1}',
  'Ton dossier est en cours d’examen. Tu seras prévenu de la décision.':
      'Your file is being reviewed. You will be told the decision.',
  'Tout est prêt : tu peux passer en ligne.':
      'Everything is ready: you can go online.',
  'Ton dossier est approuvé.':
      'Your file is approved.',
  'Ta progression':
      'Your progress',
  'Étape {v1}':
      'Step {v1}',
  'Ton inscription':
      'Your sign-up',
  'Touche « Créer un compte » : ton adresse e-mail et un mot de passe d’au moins 10 caractères, ou ton compte Google.':
      'Tap “Create an account”: your e-mail address and a password of at least 10 characters, or your Google account.',
  'Avec ton adresse e-mail, ton compte s’ouvre tout de suite, sans code. Le même compte sert aussi pour commander dans Ouimoon.':
      'With your e-mail address, your account opens at once, without a code. The same account also lets you order in Ouimoon.',
  'Ouvre ton dossier taxi':
      'Open your taxi file',
  'Taxi : aucun abonnement, ni pour les courses ni pour les voyages.':
      'Taxi: no subscription, neither for rides nor for trips.',
  'Ouvre ton dossier particulier':
      'Open your private driver file',
  'En ville, le partagé prend 3 passagers au plus, et un VIP un groupe de 4.':
      'In town, a shared ride takes 3 passengers at most, and a VIP a group of 4.',
  'En ville, le partagé prend 3 passagers au plus, et un VIP un groupe de 4. La cinquième place sert aux voyages.':
      'In town, a shared ride takes 3 passengers at most, and a VIP a group of 4. The fifth seat is for trips between towns.',
  'En ville, le partagé prend 3 passagers au plus. Un VIP prend un groupe de 4 au plus : 3 derrière, 1 devant. Une cinquième place, si ta voiture en a une, sert aux voyages.':
      'In town, a shared ride takes 3 passengers at most. A VIP takes a group of 4 at most: 3 in the back, 1 in the front. A fifth seat, if your car has one, is for trips between towns.',
  'Entre 4 et 20 secondes : ton visage dans le cadre du haut, le recto de ta carte d’identité dans le cadre du bas, dans un endroit bien éclairé.':
      'Between 4 and 20 seconds: your face in the top frame, the front of your identity card in the bottom frame, in a well-lit place.',
  'Le son n’est pas enregistré. La vidéo est gardée chiffrée et effacée 30 jours après la décision.':
      'No sound is recorded. The video is kept encrypted and deleted 30 days after the decision.',
  'Prise en main':
      'Getting started',
  'Découvre l’application':
      'Discover the app',
  'Quatre onglets : Conduire pour les courses en ville, Voyages pour les trajets entre villes, Activité pour ton historique, Compte pour ton argent et tes réglages.':
      'Four tabs: Drive for city rides, Trips for journeys between cities, Activity for your history, Account for your money and settings.',
  'Ce guide reste dans Compte, « Guide du chauffeur ».':
      'This guide stays in Account, “Driver guide”.',
  'Obligatoire pour conduire : elle sert à te proposer les clients proches et à les guider jusqu’à toi.':
      'Required to drive: it is used to offer you nearby customers and to guide them to you.',
  'Si la localisation du téléphone est éteinte, touche « Activer la localisation ».':
      'If the phone’s location is off, tap “Turn on location”.',
  'Hors ligne, « Me prévenir des courses près de moi » t’avertit quand un client cherche près de l’endroit où tu t’es arrêté.':
      'Offline, “Tell me about rides near me” warns you when a customer is looking near the place where you stopped.',
  'Ta course, étape par étape':
      'Your ride, step by step',
  'Le client a 3 minutes pour payer. Pars quand s’affiche « Course payée : rends-toi au point de départ ».':
      'The customer has 3 minutes to pay. Leave when “Ride paid: go to the pick-up point” appears.',
  'Sur place, touche « Je suis arrivé au départ ».':
      'Once there, tap “I have arrived at the pick-up”.',
  'Scanne le QR code affiché sur son téléphone, ou saisis son code à 6 chiffres : sans le bon code, la course ne commence pas.':
      'Scan the QR code shown on their phone, or type their 6-digit code: without the right code, the ride does not start.',
  'Un prix par place pour chaque trajet entre tes arrêts, de 1 à 10 000 F. Sans abonnement : Ouimoon garde 10 % du prix.':
      'One price per seat for each leg between your stops, from 1 to 10,000 F. No subscription: Ouimoon keeps 10% of the price.',
  'Scanne le QR code de chaque passager, ou saisis son code à 6 chiffres : tu es payé à son embarquement.':
      'Scan each passenger’s QR code, or type their 6-digit code: you are paid when they board.',
  'Si un passager annule moins de 12 h avant le départ, 15 % sont retenus (30 % à moins de 3 h), dont la moitié pour toi. Si tu annules, chacun est remboursé en entier.':
      'If a passenger cancels less than 12 h before departure, 15% is kept (30% under 3 h), half of it for you. If you cancel, everyone is refunded in full.',
  'Ton argent':
      'Your money',
  'Dans « Mon argent », touche « Retirer vers mon numéro » : jusqu’à 200 000 F par retrait, frais compris, vers ton numéro de retrait (Compte, « Moyens de connexion »). Le minimum y est affiché.':
      'In “My money”, tap “Withdraw to my number”: up to 200,000 F per withdrawal, fee included, to your withdrawal number (Account, “Sign-in methods”). The minimum is shown there.',
  'Frais sur les gains : {rate} % + {fixed} F, par MTN comme par Orange, affichés avant que tu confirmes. Exemple : retirer {total} F coûte {fee} F.':
      'Fees on earnings: {rate}% + {fixed} F, by MTN or Orange alike, shown before you confirm. Example: withdrawing {total} F costs {fee} F.',
  'Frais sur les gains : {rate} % + {fixed} F par MTN, {rateOrange} % + {fixedOrange} F par Orange, affichés avant que tu confirmes.':
      'Fees on earnings: {rate}% + {fixed} F by MTN, {rateOrange}% + {fixedOrange} F by Orange, shown before you confirm.',
  'Changer le point de rendez-vous':
      'Change the meeting point',
  'Tu as proposé un autre point de rendez-vous ({metres} m) : ton chauffeur doit répondre.':
      'You proposed another meeting point ({metres} m): your driver must answer.',
  'Tu as proposé un autre point de rendez-vous ({metres} m) : ton client doit répondre.':
      'You proposed another meeting point ({metres} m): your client must answer.',
  'Voir le point proposé':
      'See the proposed point',
  'Proposer un autre point':
      'Propose another point',
  'Ton chauffeur propose un autre point de rendez-vous, à {metres} m.':
      'Your driver proposes another meeting point, {metres} m away.',
  'Ton client propose un autre point de rendez-vous, à {metres} m.':
      'Your client proposes another meeting point, {metres} m away.',
  'Voir sur la carte':
      'See on the map',
  'Point de rendez-vous':
      'Meeting point',
  'Point proposé':
      'Proposed point',
  'Fais glisser la carte : le repère montre le nouveau point, à 500 m au plus du départ commandé.':
      'Drag the map: the pin shows the new point, at most 500 m from the ordered pickup.',
  'Le repère « Départ » montre le point proposé.':
      'The “Pickup” mark shows the proposed point.',
  'Proposer ce point':
      'Propose this point',
  'Ce point est à plus de 500 m du départ commandé : choisis-en un plus près.':
      'This point is more than 500 m from the ordered pickup: choose a closer one.',
  'Trop de changements de point pour cette course : retrouvez-vous au point actuel.':
      'Too many point changes for this ride: meet at the current point.',
  'Le chauffeur est au départ : le point de rendez-vous ne change plus.':
      'The driver is at the pickup: the meeting point no longer changes.',
  'La proposition a changé : regarde la nouvelle.':
      'The proposal changed: look at the new one.',
  'Cette photo est trop lourde (10 Mo au plus).':
      'This photo is too heavy (10 MB at most).',
  'Cette photo n’a pas pu être envoyée : choisis une photo JPEG ou PNG.':
      'This photo could not be sent: choose a JPEG or PNG photo.',
  'Choisir une photo':
      'Choose a photo',
  'Envoyer une photo':
      'Send a photo',
  'Je suis devant':
      'I’m outside',
  'Je suis là dans 2 minutes':
      'I’ll be there in 2 minutes',
  'J’arrive':
      'On my way',
  'La course est terminée : les messages sont fermés.':
      'The ride is over: messages are closed.',
  'La réponse n’est pas arrivée. Réessaie : le message ne sera envoyé qu’une fois.':
      'The answer did not arrive. Try again: the message will be sent only once.',
  'Le message n’est pas parti. Réessaie.':
      'The message was not sent. Try again.',
  // Something left in the car (founder, 30 December 2026).
  '1 message de {who}':
      '1 message from {who}',
  '{count} messages de {who}':
      '{count} messages from {who}',
  'ton chauffeur':
      'your driver',
  'Ton client a oublié quelque chose dans ta voiture':
      'Your rider left something in your car',
  '{who} a oublié quelque chose dans ta voiture':
      '{who} left something in your car',
  'Ouvre Ouimoon pour répondre.':
      'Open Ouimoon to answer.',
  'Objet oublié ?':
      'Left something behind?',
  'Objet trouvé ?':
      'Found something?',
  'Objet trouvé':
      'Item found',
  'Écris à {who} jusqu’à {time}':
      'Write to {who} until {time}',
  'J’ai oublié quelque chose':
      'I left something behind',
  'Regarde sur la banquette arrière':
      'Look on the back seat',
  'Où se retrouver ?':
      'Where can we meet?',
  'Je regarde tout de suite':
      'I am looking right now',
  'Je l’ai trouvé':
      'I found it',
  'Je ne vois rien':
      'I do not see anything',
  'Tu as oublié quelque chose':
      'You left something behind',
  'Le téléphone de ton chauffeur n’accepte pas les sonneries. Ton appel s’affichera à la prochaine ouverture de Ouimoon : écris aussi un message.':
      'Your driver’s phone does not accept rings. Your call will show the next time Ouimoon is opened there: write a message too.',
  'Sonnerie envoyée. C’était la dernière fois : écris aussi un message.':
      'Ring sent. That was the last time: write a message too.',
  'Sonnerie envoyée. Sans réponse, tu pourras refaire sonner à {time}.':
      'Ring sent. Without an answer, you can ring again at {time}.',
  'Tu pourras refaire sonner à {time}.':
      'You can ring again at {time}.',
  'La réponse n’est pas arrivée. Touche encore : ça ne sonnera qu’une fois.':
      'The answer did not arrive. Tap again: it will ring only once.',
  'La sonnerie n’est pas partie. Réessaie.':
      'The ring was not sent. Try again.',
  'Tu as fait sonner 3 fois. Sans réponse, l’assistance peut t’aider.':
      'You rang 3 times. Without an answer, support can help you.',
  'Il est trop tard pour faire sonner : écris un message.':
      'It is too late to ring: write a message.',
  'Sans réponse à ton message, fais sonner : 3\u00a0fois au plus.':
      'No answer to your message? Ring the phone: 3\u00a0times at most.',
  'Vous pouvez encore vous joindre jusqu’à {time}.':
      'You can still reach each other until {time}.',
  'Ouvert jusqu’à {time}':
      'Open until {time}',
  'Faire sonner son téléphone':
      'Ring their phone',
  'Ton client cherche un objet : regarde sur les sièges, sous les sièges et dans le coffre, puis réponds.':
      'Your rider is looking for something: check on the seats, under the seats and in the boot, then reply.',
  'Demander à l’assistance':
      'Ask support',
  'Les messages ne sont plus affichés. En cas de litige, l’assistance peut les relire.':
      'The messages are no longer shown. In case of a dispute, support can read them.',
  'Dis à ton chauffeur ce que tu as oublié, et où.':
      'Tell your driver what you left behind, and where.',
  'Écris à ton client ce que tu as trouvé dans ta voiture.':
      'Write to your rider about what you found in your car.',
  'Vous ne pouvez plus vous joindre : le contact direct dure 30 minutes au plus après la course.':
      'You can no longer reach each other: direct contact lasts 30 minutes at most after the ride.',
  'Décris l’objet pour pouvoir envoyer.':
      'Describe the item to be able to send.',
  'Dis ce que tu as trouvé et garde-le à l’abri : l’assistance prévient ton client. Le transport du retour est à sa charge.':
      'Say what you found and keep it safe: support will tell your rider, who pays for its return.',
  'La recherche est gratuite, sans garantie de retrouver l’objet. Le transport du retour est à ta charge.':
      'The search is free, with no guarantee of finding the item. You pay for its return.',
  'L’objet trouvé':
      'The item found',
  'Quel objet, et où ?':
      'What item, and where?',
  'Messages':
      'Messages',
  'Messages · {count} nouveau(x)':
      'Messages · {count} new',
  'Ne partage jamais ton numéro : les numéros, liens et adresses e-mail sont bloqués. Les messages sont gardés 90 jours pour l’assistance en cas de litige.':
      'Never share your number: numbers, links and e-mail addresses are blocked. Messages are kept 90 days for support in case of a dispute.',
  'Où es-tu exactement ?':
      'Where are you exactly?',
  'Pas de numéro, de lien ni d’adresse e-mail dans les messages : tout passe par Ouimoon.':
      'No number, link or e-mail address in messages: everything goes through Ouimoon.',
  'Photo indisponible':
      'Photo unavailable',
  'Photo reçue':
      'Photo received',
  'Ta photo':
      'Your photo',
  'Trop de messages d’un coup : attends un peu.':
      'Too many messages at once: wait a little.',
  'Écris un message':
      'Write a message',
  'Écris à ton chauffeur, ou envoie une photo de l’endroit où tu es.':
      'Write to your driver, or send a photo of where you are.',
  'Écris à ton client, ou envoie une photo de l’endroit où tu es.':
      'Write to your rider, or send a photo of where you are.',
  // Road reports and the arrival voice (founder, 10 December 2026).
  'Embouteillage': 'Traffic jam',
  'Accident': 'Accident',
  'Contrôle routier': 'Road check',
  'Radar': 'Speed camera',
  'Signalement': 'Report',
  '{n} mètres': '{n} metres',
  '{n} kilomètres': '{n} kilometres',
  'Signaler sur la route': 'Report on the road',
  'Signaler ici': 'Report here',
  'Les autres chauffeurs sont prévenus dès que deux chauffeurs ont signalé la même chose. Un « ? » sur la carte : un seul l’a signalé, à confirmer. Personne ne sait qui a signalé.':
      'The other drivers are told as soon as two drivers have reported the same thing. A “?” on the map: only one reported it, to be confirmed. Nobody knows who reported.',
  'Confirmé par {n} chauffeurs': 'Confirmed by {n} drivers',
  'Attention : à confirmer': 'Watch out: not confirmed yet',
  'à {d}': '{d} away',
  'Toujours là': 'Still there',
  'Plus là': 'Gone',
  'Attention, {kind} signalé à {d}.': 'Watch out, {kind} reported {d} ahead.',
  'ton client': 'your rider',
  'Tu es arrivé au point de rendez-vous de {who}.': 'You have reached {who}’s pickup point.',
  '{n} minutes': '{n} minutes',
  '{who} dans {time}.': '{who} in {time}.',
  'Arrivée dans {time}.': 'Arrival in {time}.',
  'Nouvelle course sur ton chemin, sans détour : tu gagnes {driverXaf} francs.': 'New ride on your way, no detour: you earn {driverXaf} francs.',
  'Nouvelle course sur ton chemin, léger détour pour déposer le client : tu gagnes {driverXaf} francs.': 'New ride on your way, a slight detour to drop the customer: you earn {driverXaf} francs.',
  'Nouvelle course sur ton chemin, détour moyen pour déposer le client : tu gagnes {driverXaf} francs.': 'New ride on your way, a medium detour to drop the customer: you earn {driverXaf} francs.',
  'Nouvelle course, grand détour pour déposer le client : tu gagnes {driverXaf} francs.': 'New ride, a long detour to drop the customer: you earn {driverXaf} francs.',
  'Vers la destination de {who}': 'Towards {who}’s destination',
  'Ta direction suit celle de ton client : les nouvelles courses vont dans ce sens.': 'Your direction follows your customer’s: new rides go this way.',
  'Tu es arrivé à la destination de {who}. Termine la course dès que ton client descend.': 'You have reached {who}’s destination. End the ride as soon as your passenger gets out.',
  'As-tu oublié de terminer la course ?': 'Did you forget to end the ride?',
  'As-tu oublié de terminer la course ? Si ton client est descendu, touche « Terminer la course ».': 'Did you forget to end the ride? If your passenger has got out, tap “Finish the ride”.',
  'As-tu oublié de terminer la course ? Tant qu’elle reste ouverte, ton argent attend.': 'Did you forget to end the ride? As long as it stays open, your money waits.',
  'Termine la course dès que ton client descend, et rappelle-lui de valider son arrivée : tu es payé aussitôt.': 'End the ride as soon as your passenger gets out, and remind them to confirm their arrival: you are paid at once.',
  'En descendant, valide ton arrivée : la question s’affiche ici dès que ton chauffeur termine.': 'When you get out, confirm your arrival: the question shows here as soon as your driver ends the ride.',
  '{kind} confirmé : les chauffeurs autour sont prévenus.': '{kind} confirmed: drivers around are alerted.',
  '{kind} signalé. Merci !': '{kind} reported. Thank you!',
  'Merci : c’est noté.': 'Thank you: noted.',
  'Tu dois être en ligne et à moins d’un kilomètre de l’endroit pour le signaler ou le confirmer.':
      'You must be online and less than a kilometre from the place to report or confirm it.',
  // Founder, 11 December 2026: the condition of the car, classed by the driver, checked by Ouimoon.
  'Correct': 'Fair',
  'Bon': 'Good',
  'Excellent': 'Excellent',
  'Propre, roule bien, quelques traces d’usure': 'Clean, runs well, a few signs of wear',
  'Carrosserie et intérieur soignés, pneus en bon état': 'Well-kept body and interior, tyres in good condition',
  'Comme neuve, aucune trace, climatisation qui marche': 'Like new, no marks, working air conditioning',
  'Le niveau choisi est plus haut que ce que montrent les photos.': 'The level you chose is higher than what the photos show.',
  'Les photos de ta voiture ne permettent pas de juger son état.': 'Your car’s photos do not show its condition well enough.',
  'Les photos ne correspondent pas à la voiture de ton dossier.': 'The photos do not match the car in your file.',
  'État de ma voiture': 'My car’s condition',
  'Envoyé. Un agent de Ouimoon va vérifier ton choix.': 'Sent. A Ouimoon agent will check your choice.',
  'C’est déjà le niveau validé de ta voiture.': 'This is already your car’s approved level.',
  'Seul un chauffeur approuvé peut classer sa voiture.': 'Only an approved driver can rate their car.',
  'Tu as déjà changé 5 fois en 24 h. Réessaie plus tard.': 'You have already changed it 5 times in 24 hours. Try again later.',
  'En vérification : {level}': 'Being checked: {level}',
  'Tes clients voient « {level} » jusqu’à la décision.': 'Your riders see “{level}” until the decision.',
  'Un agent la vérifie sur les photos de ta voiture.': 'An agent checks it on your car’s photos.',
  'Non validé : {level}': 'Not approved: {level}',
  'Validé : {level}': 'Approved: {level}',
  'C’est ce que voient tes clients pendant la course.': 'This is what your riders see during the ride.',
  'Pas encore classée': 'Not rated yet',
  'Choisis le niveau qui décrit vraiment ta voiture.': 'Choose the level that truly describes your car.',
  'Comment est ta voiture ?': 'What condition is your car in?',
  'Carrosserie, propreté, pneus et intérieur.': 'Bodywork, cleanliness, tyres and interior.',
  'Envoyer pour vérification': 'Send for checking',
  'Un agent de Ouimoon vérifie ton choix sur les photos de ta voiture. Seul le niveau validé est montré à tes clients.':
      'A Ouimoon agent checks your choice on your car’s photos. Only the approved level is shown to your riders.',
  'Cela ne change rien à ce que tu gagnes.': 'It changes nothing in what you earn.',
  'État : {level}': 'Condition: {level}',
  // Reasons of an examiner's decision (12 December 2026), codes of apps/admin/lib/src/review_reasons.dart.
  'Photo floue ou trop sombre': 'Photo blurry or too dark',
  'Photo mal cadrée': 'Photo badly framed',
  'Plaque d’immatriculation illisible': 'Number plate unreadable',
  'Ce n’est pas le véhicule déclaré': 'Not the declared vehicle',
  'Véhicule non éligible': 'Vehicle not eligible',
  'Pièce illisible': 'Document unreadable',
  'Pièce incomplète': 'Document incomplete',
  'Pièce expirée': 'Document expired',
  'Ce n’est pas la pièce demandée': 'Not the requested document',
  'Pièce non conforme': 'Document not compliant',
  'Nom différent de celui du compte': 'Name different from the one on the account',
  'Catégorie de permis insuffisante': 'Licence category not sufficient',
  'Pièce qui ne correspond pas au véhicule': 'Document does not match the vehicle',
  'Assurance qui ne couvre pas le transport de passagers': 'Insurance does not cover carrying passengers',
  'Éléments manquants': 'Missing items',
  'Photos à refaire': 'Photos to redo',
  'Pièce d’identité ou permis à refaire': 'Identity document or licence to redo',
  'Pièces du véhicule à refaire': 'Vehicle documents to redo',
  'Pièces à refaire': 'Documents to redo',
  'Plusieurs éléments à reprendre': 'Several items to fix',
  'Identité qui ne correspond pas aux pièces': 'Identity does not match the documents',
  'Conditions pour conduire non remplies': 'Driving conditions not met',
  'Un autre dossier existe déjà': 'Another application already exists',
  'Dossier complet et conforme': 'Application complete and compliant',
  'Approuvé, une pièce reste à envoyer': 'Approved, a document is still to be sent',
  // Authorization withdrawn (founder, 13 December 2026).
  'Pièces fausses ou fraude au dossier': 'False documents or application fraud',
  'Conduite dangereuse': 'Dangerous driving',
  'Plaintes répétées de clients': 'Repeated complaints from riders',
  'Comportement inacceptable': 'Unacceptable behaviour',
  'Véhicule non conforme': 'Vehicle not compliant',
  'Paiements demandés hors de l’application': 'Payments asked outside the app',
  'À ta demande': 'At your request',
  'Autre motif': 'Other reason',
  'Autorisation retirée': 'Authorization withdrawn',
  'Motif : {reason}': 'Reason: {reason}',
  'Décidé le {day} par l’équipe Ouimoon.': 'Decided on {day} by the Ouimoon team.',
  'Tu ne reçois plus de courses ni de réservations de voyages.': 'You no longer receive rides or trip bookings.',
  'Ton dossier, tes pièces et ton historique sont gardés : rien n’est effacé.':
      'Your application, your documents and your history are kept: nothing is deleted.',
  'Tu peux déposer un nouveau dossier : un agent l’examinera avant toute nouvelle course.':
      'You can send a new application: an agent will review it before any new ride.',
  'Ton nouveau dossier est enregistré : un agent l’examinera avant toute nouvelle course.':
      'Your new application is saved: an agent will review it before any new ride.',
  'Déposer un nouveau dossier': 'Send a new application',
  'Une question sur cette décision ? Écris à l’assistance Ouimoon :': 'A question about this decision? Write to Ouimoon support:',
  'Écrire': 'Write',
  'Copier': 'Copy',
  'Adresse copiée.': 'Address copied.',
  'Ou choisis un autre type de chauffeur pour ton nouveau dossier.': 'Or choose another type of driver for your new application.',
  'Ton autorisation de conduire avec Ouimoon a été retirée.': 'Your authorization to drive with Ouimoon has been withdrawn.',
  // The passenger's map follows his driver's car (founder, 15 December 2026).
  'Recentrer sur le taxi': 'Re-centre on the taxi',
  // The road time of the voyages and the arrival in real time (founder, 15 December 2026).
  '1 courte pause': '1 short break',
  '{n} courtes pauses': '{n} short breaks',
  '1 pause repas': '1 meal break',
  '{n} pauses repas': '{n} meal breaks',
  'Environ {time} de route · {km}': 'About {time} on the road · {km}',
  '+ {time} de pauses prévues par le chauffeur ({breaks})': '+ {time} of breaks planned by the driver ({breaks})',
  '+ environ {time} de pauses prévues par le chauffeur': '+ about {time} of breaks planned by the driver',
  'Le chauffeur n’a pas annoncé de pause.': 'The driver has not announced any break.',
  'Les arrêts en route sont compris dans l’heure d’arrivée.': 'The stops on the way are included in the arrival time.',
  'Arrivée estimée vers {hour}': 'Estimated arrival around {hour}',
  'De {from} à {to}, sans les pauses.': 'From {from} to {to}, not counting breaks.',
  'Voir la route sur la carte': 'See the road on the map',
  'Mon voyage': 'My trip',
  'Ce voyage ne peut plus être suivi.': 'This trip can no longer be followed.',
  'Connexion perdue. On réessaie tout seul.': 'Connection lost. Trying again by itself.',
  'Arrivé à {place}': 'Arrived in {place}',
  'Départ prévu {when}': 'Departure planned: {when}',
  'La voiture apparaîtra ici dès que le chauffeur aura démarré le voyage.': 'The car will show here as soon as the driver has started the trip.',
  'Environ {time} de route · {km}, + {breaks} de pauses': 'About {time} on the road · {km}, + {breaks} of breaks',
  'La voiture arrive à ton arrêt': 'The car is arriving at your stop',
  'Tu arrives': 'You are arriving',
  'La voiture arrive dans environ {time}': 'The car arrives in about {time}',
  'Arrivée dans environ {time}': 'Arrival in about {time}',
  'Vers {hour} à {place} · encore {km}': 'Around {hour} in {place} · {km} to go',
  'Les pauses prévues par le chauffeur sont comptées.': 'The breaks planned by the driver are counted.',
  'La voiture est en route': 'The car is on its way',
  'En route': 'On the road',
  'Arrivée à {place} prévue par le chauffeur vers {hour}': 'Arrival in {place} planned by the driver around {hour}',
  'La voiture est à l’arrêt depuis {time}.': 'The car has been standing still for {time}.',
  'Calculé avec la position de ton téléphone.': 'Worked out from your own phone’s position.',
  'La position de la voiture n’arrive plus pour l’instant (réseau). On réessaie tout seul.': 'The car’s position is not coming through for now (network). Trying again by itself.',
  'Dernière position de la voiture : il y a {time}.': 'Last position of the car: {time} ago.',
  'Tu peux démarrer au plus tôt 30 minutes avant l’heure annoncée.': 'You can start 30 minutes before the announced time at the earliest.',
  'Terminer le voyage ?': 'End the trip?',
  'Tes passagers ne verront plus ta voiture et ta position sera effacée.': 'Your passengers will no longer see your car and your position will be erased.',
  'Continuer la route': 'Keep driving',
  'Je suis arrivé': 'I have arrived',
  'Voyage terminé': 'Trip ended',
  'Ta position n’est plus partagée.': 'Your position is no longer shared.',
  'Reprendre la route': 'Back on the road',
  'Arrivée en temps réel': 'Arrival in real time',
  'Au départ, touche « Démarrer le voyage » : tes passagers qui ont payé voient ta voiture et l’heure d’arrivée. Garde Ouimoon ouvert pendant la route.': 'When you leave, tap “Start the trip”: your passengers who have paid see your car and the arrival time. Keep Ouimoon open on the road.',
  'Démarrer le voyage': 'Start the trip',
  'Des passagers n’ont pas donné leur code': 'Some passengers have not given their code',
  'Partir quand même': 'Leave anyway',
  'Demander les codes': 'Ask for the codes',
  'Possible 30 minutes avant le départ ({hour}).': 'Possible 30 minutes before departure ({hour}).',
  'Tu es en route': 'You are on the road',
  '{place} dans environ {time} (vers {hour})': '{place} in about {time} (around {hour})',
  'La position de ton téléphone est introuvable : active la localisation, sinon tes passagers ne te voient pas.': 'Your phone’s position cannot be found: turn on location, otherwise your passengers cannot see you.',
  'Pas de réseau : ta position repartira dès qu’il revient.': 'No network: your position will be sent again as soon as it is back.',
  'Tes passagers qui ont payé voient ta voiture. Garde Ouimoon ouvert pendant la route.': 'Your passengers who have paid see your car. Keep Ouimoon open on the road.',
  'Suivre le voyage': 'Follow the trip',
  'Trouver': 'Find',
  'Départ et passagers': 'Departure and passengers',
  'Pauses prévues sur la route': 'Breaks planned on the road',
  'Tes clients les voient avec le temps de route.': 'Your clients see them with the road time.',
  'Courtes pauses (10 min)': 'Short breaks (10 min)',
  'Pauses repas (30 min)': 'Meal breaks (30 min)',
  // The driver's navigation view (15 December 2026).
  'Ouvrir le panneau de conduite': 'Open the driving panel',
  'Réduire le panneau de conduite': 'Close the driving panel',
  'Recentrer': 'Re-centre',
  'Au point de départ': 'At the pickup point',
  'Arrivée de {who}': '{who}’s drop-off',
  'Ta direction': 'Your direction',
  'Code': 'Code',
  'Attends que ton client ait payé': 'Wait until your client has paid',
  'En attente du paiement du client': 'Waiting for the client’s payment',
  'Lieux : © contributeurs OpenStreetMap, Overture Maps, Wikidata, GeoNames, OMS':
      'Places: © OpenStreetMap contributors, Overture Maps, Wikidata, GeoNames, WHO',
  'Lieux : © contributeurs OpenStreetMap, Overture Maps, Foursquare, Wikidata, GeoNames, OMS ; en France : IGN, Base Adresse Nationale':
      'Places: © OpenStreetMap contributors, Overture Maps, Foursquare, Wikidata, GeoNames, WHO; in France: IGN, Base Adresse Nationale',
  'Ton client propose un autre point de rendez-vous': 'Your client suggests another meeting point',
  // « Mes pièces » (founder, 16 December 2026, K58).
  'Mes pièces': 'My documents',
  'Pièce d’identité': 'Identity document',
  'Permis de conduire': 'Driving licence',
  'Carte grise': 'Vehicle registration certificate',
  'Attestation d’assurance': 'Insurance certificate',
  'Visite technique': 'Vehicle inspection',
  'Autorisation du propriétaire': 'Owner’s authorisation',
  'Licence de transport': 'Transport licence',
  'Carte bleue du taxi': 'Taxi “blue card”',
  'Une photo nette, de jour, de la voiture de ton dossier.': 'A clear daylight photo of the car in your file.',
  'Ta carte nationale d’identité ou ton passeport, entier et lisible.': 'Your national identity card or passport, whole and readable.',
  'Ton permis en cours de validité, entier et lisible.': 'Your valid licence, whole and readable.',
  'La carte grise de la voiture de ton dossier.': 'The registration certificate of the car in your file.',
  'L’attestation en cours de validité de ta voiture.': 'Your car’s valid insurance certificate.',
  'Le certificat en cours de validité.': 'The valid certificate.',
  'Le papier signé du propriétaire qui t’autorise à utiliser la voiture.': 'The paper signed by the owner allowing you to use the car.',
  'Celle de l’exploitant du taxi, première catégorie.': 'The taxi operator’s licence, first category.',
  'La carte de transport public délivrée pour le taxi.': 'The public transport card issued for the taxi.',
  'Avant de la voiture': 'Front of the car',
  '{piece} : c’est envoyé. Un agent de Ouimoon va regarder.': '{piece}: sent. A Ouimoon agent will look at it.',
  'Cette pièce est déjà acceptée et encore valable : garde-la.': 'This document is already accepted and still valid: keep it.',
  'Un agent a déjà cette pièce. Attends sa réponse.': 'An agent already has this document. Wait for the answer.',
  'Cette image a été refusée : photographie la pièce en entier, nette et lisible (JPEG ou PNG).': 'This image was refused: photograph the whole document, clear and readable (JPEG or PNG).',
  'Ce dossier ne reçoit plus de pièces. Actualise.': 'This file no longer accepts documents. Refresh.',
  '1 pièce à envoyer': '1 document to send',
  '{count} pièces à envoyer': '{count} documents to send',
  'Tout est envoyé': 'Everything is sent',
  'Dossier complet': 'File complete',
  'Une pièce obligatoire n’est plus valable : les nouvelles courses reprennent dès que la nouvelle est acceptée.': 'A required document is no longer valid: new rides resume as soon as the new one is accepted.',
  'Tu continues de rouler pendant qu’un agent regarde tes pièces.': 'You keep driving while an agent looks at your documents.',
  'Toutes tes pièces sont acceptées. Rien à faire.': 'All your documents are accepted. Nothing to do.',
  'À envoyer': 'Not sent yet',
  'Expirée pendant l’examen : envoies-en une autre': 'Expired while being checked: send another one',
  'Expirée : envoie la nouvelle': 'Expired: send the new one',
  'À refaire': 'To redo',
  'Acceptée, valable jusqu’au {day}': 'Accepted, valid until {day}',
  'Un agent la regarde. Rien à faire.': 'An agent is looking at it. Nothing to do.',
  'Reçue, mais aucun agent ne l’a en examen : envoie-la de nouveau.': 'Received, but no agent is reviewing it: send it again.',
  'Cette pièce ne peut pas être changée maintenant : elle est déjà acceptée et valable, un agent la regarde, ou le dossier est fermé.': 'This document can’t be changed right now: it is already accepted and valid, an agent is reviewing it, or the file is closed.',
  'Acceptées': 'Accepted documents',
  'Valable jusqu’au {day}': 'Valid until {day}',
  'Une pièce acceptée et encore valable ne se remplace pas. Seule l’équipe Ouimoon voit tes pièces.': 'A document that is accepted and still valid cannot be replaced. Only the Ouimoon team sees your documents.',
  'Voir où en sont tes pièces.': 'See where your documents stand.',
  'Une pièce est à renouveler pour recevoir de nouvelles courses.': 'A document must be renewed to receive new rides.',
  '1 pièce à envoyer. Tu continues de rouler.': '1 document to send. You keep driving.',
  '{count} pièces à envoyer. Tu continues de rouler.': '{count} documents to send. You keep driving.',
  'Tout est envoyé. Un agent regarde tes pièces.': 'Everything is sent. An agent is looking at your documents.',
  'Toutes acceptées.': 'All accepted.',
  'Ouvrir mes pièces': 'Open my documents',
  'Aucun lieu trouvé. Vérifie l’écriture, ou essaie un quartier ou un lieu connu.': 'No place found. Check the spelling, or try a neighbourhood or a well-known place.',
  'Tu ne vois pas la page de paiement ? Le navigateur l’a peut-être bloquée : touche « Ouvrir la page de paiement ».': 'Can’t see the payment page? The browser may have blocked it: tap “Open the payment page”.',
  'Rien à retirer pour l’instant : ton crédit et tes gains sont à 0 F.': 'Nothing to withdraw for now: your credit and your earnings are at 0 F.',
  'Choisis d’abord un niveau.': 'Choose a level first.',
  'Ce niveau est déjà en vérification. Choisis-en un autre pour changer.': 'This level is already being checked. Choose another one to change it.',
  'C’est déjà le niveau validé de ta voiture. Choisis-en un autre pour changer.': 'This is already your car’s approved level. Choose another one to change it.',
  'Choisis d’abord le problème, en haut.': 'First choose the problem, above.',
  'Écris ce qui s’est passé pour pouvoir envoyer.': 'Write what happened to be able to send.',
  'Écris ton message ici': 'Write your message here',
  'Places de ma voiture': 'My car’s seats',
  'Regarde ta carte grise : le nombre de personnes y est écrit, chauffeur compris.': 'Look at your registration certificate: the number of people is written there, driver included.',
  'Places en tout, avec la tienne': 'Seats in all, including yours',
  'Souvent 5 pour une berline.': 'Often 5 for a saloon car.',
  'Places pour les passagers': 'Seats for passengers',
  'Sans la tienne, 5 au maximum.': 'Without yours, 5 at most.',
  'Vérifie bien : une fois enregistrés, ces nombres ne changent plus.': 'Check carefully: once saved, these numbers can’t be changed.',
  'Écris un nombre entre 2 et 99 (souvent 5).': 'Write a number between 2 and 99 (often 5).',
  'Écris un nombre entre 1 et 5.': 'Write a number between 1 and 5.',
  'Ton dossier n’a pas pu être lu. Réessaie.': 'Your file could not be read. Try again.',
  'Ça n’a pas pu être enregistré. Réessaie.': 'It could not be saved. Try again.',
  'Les places de ta voiture sont enregistrées.': 'Your car’s seats are saved.',
  'Ouvre l’app Réglages de ton iPhone, puis « Notifications », puis « Ouimoon ».': 'Open your iPhone’s Settings app, then “Notifications”, then “Ouimoon”.',
  'Active « Autoriser les notifications ».': 'Turn on “Allow Notifications”.',
  'Touche « Notifications », puis autorise.': 'Tap “Notifications”, then allow them.',
  'Ouvre « Autorisations », puis autorise « Notifications ».': 'Open “Permissions”, then allow “Notifications”.',
  'Les notifications sont encore bloquées. Relance Ouimoon après avoir changé le réglage.': 'Notifications are still blocked. Restart Ouimoon after changing the setting.',
  'Les notifications sont encore bloquées.': 'Notifications are still blocked.',
  'Ouvre l’app Réglages de ton iPhone, puis « Apps », puis « Safari » (ou le navigateur que tu utilises).': 'Open the Settings app on your iPhone, then “Apps”, then “Safari” (or the browser you use).',
  'Touche « Appareil photo », puis « Autoriser ».': 'Tap “Camera”, then “Allow”.',
  'Touche « Autorisations », puis « Appareil photo », puis autorise.': 'Tap “Permissions”, then “Camera”, then allow it.',
  'Ouvre « Autorisations », puis autorise « Appareil photo ».': 'Open “Permissions”, then allow “Camera”.',
  'Autoriser la caméra': 'Allow the camera',
  'Ouvre les réglages du téléphone, puis Applications, Ouimoon, Autorisations, Appareil photo.': 'Open the phone settings, then Apps, Ouimoon, Permissions, Camera.',
  'Ouvre les réglages du téléphone, puis Applications, Ouimoon, Notifications.': 'Open your phone’s settings, then Apps, Ouimoon, Notifications.',
  'Autoriser les notifications': 'Allow notifications',
  'Autoriser ma position': 'Allow my location',
  'Elle sert à trouver ton point de départ, à te montrer la voiture qui arrive et, à la fin, à confirmer que tu es bien arrivé.': 'It is used to find your pickup point, to show you the car on its way and, at the end, to confirm that you have arrived.',
  'Si ton application d’e-mail ne s’ouvre pas, écris-nous à {address}.': 'If your email app does not open, write to us at {address}.',
  'Aucune application d’e-mail ne s’est ouverte. Écris-nous à {address}.': 'No email app opened. Write to us at {address}.',
  'Ton compte est suspendu. Pour en savoir plus, écris-nous à {address}.': 'Your account is suspended. To find out more, write to us at {address}.',
  'Copier l’adresse': 'Copy the address',
  'Il manque le nombre de places de ta voiture : aucune demande ne peut t’arriver.': 'Your car’s number of seats is missing: no request can reach you.',
  'Ajouter mes places': 'Add my seats',
  'Notifications bloquées : téléphone verrouillé, une course peut passer sans sonner.': 'Notifications blocked: with your phone locked, a ride may come without ringing.',
  'Compris': 'Got it',
  'Payer autrement': 'Pay another way',
  'Rien ne vient ? Tu peux payer autrement. Si les deux paiements sont confirmés, un seul paie : l’argent de l’autre ira dans ton crédit Ouimoon.':
      'Nothing coming? You can pay another way. If both payments are confirmed, only one pays: the money of the other goes to your Ouimoon credit.',
  'Ce paiement n’a pas servi : le service était déjà payé, ou le délai était passé. Son argent est dans ton crédit Ouimoon.':
      'This payment was not used: the service was already paid, or the time had run out. Its money is in your Ouimoon credit.',
  'Mobile Money a déjà été sollicité autant que possible pour ce paiement : personne d’autre ne recevra de demande pour l’instant. Attends la réponse, ou paie avec ton crédit Ouimoon.':
      'Mobile Money has already been asked as often as possible for this payment: nobody else will get a request for now. Wait for the answer, or pay with your Ouimoon credit.',
  'Notifications bloquées : si Ouimoon passe derrière une autre application, une course peut arriver sans sonner.':
      'Notifications blocked: if Ouimoon goes behind another app, a ride may come without ringing.',
  'Ouimoon est resté caché plus d’une minute : aucune course ne pouvait t’arriver pendant ce temps. Te revoilà visible.':
      'Ouimoon stayed hidden for more than a minute: no ride could reach you meanwhile. You are visible again.',
  'Garde cette page devant toi, écran allumé : ton client te suit sur la carte.':
      'Keep this page in front of you, screen on: your client follows you on the map.',
  'Garde cette page devant toi, écran allumé : sinon, aucune course ne t’arrive.':
      'Keep this page in front of you, screen on: otherwise no ride reaches you.',
  'Les autoriser': 'Allow them',
  'Voir ce qui bloque': 'See what is blocking',
  'Voir comment les autoriser': 'See how to allow them',
  'Merci. Ton chauffeur est payé.': 'Thank you. Your driver is paid.',
  'Course terminée. L’assistance regarde ce qui s’est passé.': 'Ride over. Support is looking at what happened.',
  'Cette course n’attend plus ta réponse. Un problème ? Signale-le dans Activité.': 'This ride no longer needs your answer. A problem? Report it in Activity.',
  'Course du {moment}': 'Ride of {moment}',
  'Dire si je suis bien arrivé': 'Say whether I arrived',
  'Course terminée. Regarde ta part dans « Mon argent ».': 'Ride ended. See your share in “My money”.',
  'Cette question a déjà sa réponse.': 'This question already has its answer.',
  'Dire ce qui s’est passé': 'Say what happened',
  'C’est noté': 'Noted',
  'Non': 'No',
  'Es-tu bien arrivé ?': 'Did you arrive?',
  'Ton argent reste bloqué. L’assistance te répond sous 24 h, dans Activité.': 'Your money stays on hold. Support answers you within 24 h, in Activity.',
  'Ton chauffeur a terminé la course.': 'Your driver ended the ride.',
  'Ton chauffeur a terminé la course à {distance} de ton arrivée.': 'Your driver ended the ride {distance} from your destination.',
  'Si tu dis oui, il est payé. Si tu dis non, ton argent reste bloqué et l’assistance regarde.': 'If you say yes, your driver is paid. If you say no, your money stays on hold and support looks into it.',
  'Tu peux répondre {until}. Ensuite, il est payé. Si ton téléphone est loin de l’arrivée, l’assistance décide.': 'You can answer {until}. After that, your driver is paid. If your phone is far from the destination, support decides.',
  'Tu peux répondre {until}. Ensuite, il peut être payé sans ta réponse.': 'You can answer {until}. After that, your driver may be paid without your answer.',
  'Oui, je suis arrivé': 'Yes, I have arrived',
  'Course terminée : ta part attend la décision de l’assistance.': 'Ride ended: your share is waiting for support’s decision.',
  'Course terminée : ta part attend la réponse de ton client, {until} au plus tard.': 'Ride ended: your share is waiting for your passenger’s answer, {until} at the latest.',
  'Terminer loin de l’arrivée ?': 'End far from the destination?',
  'Ta position n’est pas connue.': 'Your location is not known.',
  'Tu es à {distance} de l’arrivée.': 'You are {distance} from the destination.',
  'Si ton client ne répond pas, tes {driverXaf} F arrivent 1 h après. Si son téléphone est loin de l’arrivée, l’assistance décide.': 'If your passenger does not answer, your {driverXaf} F arrive 1 h later. If their phone is far from the destination, support decides.',
  'Continuer la course': 'Keep driving',
  'Terminer quand même': 'End anyway',
  'Aucun lieu trouvé. Vérifie l’écriture, ou touche l’endroit sur la carte.': 'No place found. Check the spelling, or tap the place on the map.',
  'Nouvelle version d’Ouimoon': 'New version of Ouimoon',
  'Mettre à jour': 'Update',
  'Mets à jour Ouimoon': 'Update Ouimoon',
  'Cette version ne marche plus. La mise à jour est gratuite et ton compte reste connecté.': 'This version no longer works. The update is free and you stay signed in.',
  'Le Play Store ne s’ouvre pas. Ouvre-le toi-même et cherche « Ouimoon ».': 'The Play Store does not open. Open it yourself and search for “Ouimoon”.',
  'J’ai une course en cours': 'I have a ride under way',
  'courses en ville': 'city rides',
  'voyages': 'trips',
  'recharges': 'top-ups',
  'retraits': 'withdrawals',
  'Les courses en ville sont en pause pour le moment.': 'City rides are paused for now.',
  'En pause pour le moment : {services}.': 'Paused for now: {services}.',
  'Un instant…': 'One moment…',
  'Pas de connexion. Réessaie dans un instant.': 'No connection. Try again in a moment.',
  'En créant ton compte, tu confirmes avoir 18 ans ou plus et tu acceptes les {terms} et les {privacy}.': 'By creating your account, you confirm you are 18 or older and accept the {terms} and the {privacy}.',
  'conditions d’utilisation': 'terms of use',
  'règles de confidentialité': 'privacy rules',
  'Conditions d’utilisation': 'Terms of use',
  'Confidentialité': 'Privacy',
  'La page ne s’ouvre pas. Elle est sur {address}.': 'The page does not open. It is at {address}.',
  'Aide': 'Help',
  'Aide Ouimoon': 'Ouimoon help',
  'Comment payer ma course ?': 'How do I pay for my ride?',
  'Avec MTN Mobile Money, Orange Money ou ton solde Ouimoon, une fois la course acceptée par un chauffeur. Jamais en espèces : ce qui est payé hors de l’application ne peut pas être remboursé.': 'With MTN Mobile Money, Orange Money or your Ouimoon balance, once a driver has accepted the ride. Never in cash: what is paid outside the app cannot be refunded.',
  'Mon paiement n’est pas passé': 'My payment did not go through',
  'Attends une minute : la confirmation peut être lente. Toujours rien ? Touche « Payer autrement » et choisis un autre moyen. Si l’argent est parti deux fois, le surplus revient dans « Mon argent ».': 'Wait a minute: the confirmation can be slow. Still nothing? Tap “Pay another way” and choose another method. If the money left twice, the extra comes back to “My money”.',
  'Aucun chauffeur ne répond': 'No driver answers',
  'La recherche dure 2 minutes et ne coûte rien. Relance-la, ou avance ton point de départ vers une rue plus passante. Tôt le matin et tard le soir, il y a moins de chauffeurs.': 'The search lasts 2 minutes and costs nothing. Start it again, or move your pickup point to a busier street. There are fewer drivers early in the morning and late at night.',
  'Annuler et être remboursé': 'Cancel and get a refund',
  'En ville, tu annules sans frais tant que tu n’es pas à bord : l’argent revient dans « Mon argent ». Pour un voyage, tout est rendu jusqu’à 12 h avant le départ ; ensuite 15 % est retenu, puis 30 % à moins de 3 h.': 'In town, you cancel for free until you are on board: the money comes back to “My money”. For a trip, everything is returned up to 12 h before departure; then 15% is kept, then 30% less than 3 h before.',
  'Signaler un problème ou contester un paiement': 'Report a problem or dispute a payment',
  'Ouvre « Activité » et touche la course ou le voyage. « Signaler un problème » prévient l’assistance. Pour que ton argent attende sa décision, touche « Contester le paiement » : au plus 4 h après la fin d’une course en ville, ou 48 h après ta montée pour un voyage.': 'Open “Activity” and tap the ride or the trip. “Report a problem” tells support. To have your money wait for their decision, tap “Dispute the payment”: within 4 hours of the end of a city ride, or within 48 hours of boarding for a trip.',
  'J’ai oublié un objet dans la voiture': 'I left something in the car',
  'Ouvre « Activité », touche la course, puis « Objet oublié ? ». Pendant 30 minutes, tu peux écrire à ton chauffeur, l’appeler ou faire sonner son téléphone. Ensuite, l’assistance le contacte pour toi : la recherche est gratuite, sans garantie, et le transport du retour est à ta charge.': 'Open “Activity”, touch the ride, then “Left something behind?”. For 30 minutes you can write to your driver, call them or make their phone ring. After that, support contacts them for you: the search is free, with no guarantee, and you pay for the return transport.',
  'Je ne reçois pas de courses': 'I receive no rides',
  'Vérifie que tu es « En ligne », que la position est autorisée et que tes pièces sont valables. Rapproche-toi d’un quartier animé, et active les notifications dans Compte.': 'Check that you are “Online”, that location is allowed and that your documents are valid. Move closer to a busy area, and turn on notifications in Account.',
  'Le client n’est pas là': 'The passenger is not there',
  'Attends 5 minutes au point de départ, puis touche « Client absent ». La course est close et le client est remboursé.': 'Wait 5 minutes at the pickup point, then tap “Client absent”. The ride is closed and the passenger is refunded.',
  'Quand suis-je payé ?': 'When am I paid?',
  'En ville, tu vois ta part dans « Mon argent » dès que ton client a payé : « Versement en attente ». Elle est à toi dès qu’il confirme son arrivée, ou 10 minutes après la fin s’il ne répond pas et que son téléphone est au point d’arrivée. Sinon, elle arrive 1 h après au plus, sauf si son téléphone est loin de l’arrivée : l’assistance décide alors. Termine toujours la course au moment où ton client descend, et rappelle-lui de valider son arrivée. Pour un voyage, tu reçois 30 % de ta part dès que le passager est à bord, son code validé, et le reste quand il confirme son arrivée, ou 4 h après s’il ne dit rien ni ne signale rien. Un paiement contesté attend la décision de l’assistance.': 'In town, you see your share in “My money” as soon as your passenger has paid: “Payment pending”. It is yours as soon as they confirm their arrival, or 10 minutes after the end if they do not answer and their phone is at the destination. Otherwise it arrives within 1 h, unless their phone is far from the destination: support then decides. Always end the ride when your passenger gets out, and remind them to confirm their arrival. For a trip between towns, you receive 30% of your share as soon as the passenger is on board with a checked code, and the rest when they confirm their arrival, or 4 h later if they say and report nothing. A disputed payment waits for support’s decision.',
  'Retirer mes gains': 'Withdraw my earnings',
  'Dans « Mon argent », touche « Retirer vers mon numéro ». Les frais sont affichés avant que tu confirmes.': 'In “My money”, tap “Withdraw to my number”. The fee is shown before you confirm.',
  'Mon dossier attend ou a été refusé': 'My file is waiting or was refused',
  '« Mon profil chauffeur » montre où il en est et ce qu’il manque. Tu peux corriger une pièce et renvoyer le dossier.': '“My driver profile” shows where it stands and what is missing. You can correct a document and send the file again.',
  'Un problème avec un client': 'A problem with a passenger',
  'Pendant la course, touche « Signaler un problème ». Après, ouvre la course dans « Activité ».': 'During the ride, tap “Report a problem”. Afterwards, open the ride in “Activity”.',
  'J’ai oublié mon mot de passe': 'I forgot my password',
  'À la connexion, touche « Mot de passe oublié ? » : un code arrive par e-mail. Regarde aussi dans les courriers indésirables.': 'When signing in, tap “Forgot password?”: a code arrives by e-mail. Check the spam folder too.',
  'Dans Compte, touche « Mes données », puis « Supprimer mon compte ».': 'In Account, tap “My data”, then “Delete my account”.',
  'Explique ton problème ici, avec la date et le trajet s’il s’agit d’une course.\n\n\n{app}, version {build}': 'Explain your problem here, with the date and the route if it is about a ride.\n\n\n{app}, version {build}',
  'Tu n’as pas trouvé ?': 'Did not find it?',
  'Écris-nous : l’assistance lit chaque message.': 'Write to us: support reads every message.',
  'Écrire à l’assistance': 'Write to support',
  'En danger ?': 'In danger?',
  'Appeler la police, la gendarmerie ou les pompiers': 'Call the police, the gendarmerie or the fire brigade',
  'Les règles': 'The rules',
  'Essai gratuit, puis abonnement de 30 jours': 'Free trial, then a 30-day subscription',
  'Gratuit pour le moment': 'Free for now',
  'Gratuit jusqu’au {day}, puis {price} pour 30 jours': 'Free until {day}, then {price} for 30 days',
  'Essai de {days}, puis {price} pour 30 jours': 'Trial of {days}, then {price} for 30 days',
  'Particulier : {terms}.': 'Private driver: {terms}.',
  'Ta première course terminée et payée lance ton essai gratuit.': 'Your first finished and paid ride starts your free trial.',
  'Ta première course terminée et payée lance ton essai gratuit : {days}.': 'Your first finished and paid ride starts your free trial: {days}.',
  'Ensuite, un abonnement de 30 jours, depuis « Mon accès chauffeur ». Rien n’est renouvelé sans toi.': 'Then a 30-day subscription, from “My driver access”. Nothing renews without you.',
  'Ensuite, {price} pour 30 jours, depuis « Mon accès chauffeur ». Rien n’est renouvelé sans toi.': 'Then {price} for 30 days, from “My driver access”. Nothing renews without you.',
  'Aucun abonnement n’est demandé pour le moment.': 'No subscription is asked for now.',
  'Aucun abonnement n’est demandé pour le moment. Si cela change, tu es prévenu et tu as d’abord un essai gratuit.': 'No subscription is asked for now. If that changes, you are told and you get a free trial first.',
  'Tu conduis gratuitement au moins jusqu’au {day}.': 'You drive for free at least until {day}.',
  'Tu es dans ton essai gratuit.': 'You are in your free trial.',
  'Tu peux recevoir ta première réservation.': 'You can receive your first booking.',
  'Ton essai gratuit commencera seulement après ta première course payée et terminée.': 'Your free trial starts only after your first paid and finished ride.',
  'Ton essai gratuit de {days} commencera seulement après ta première course payée et terminée.': 'Your free trial of {days} starts only after your first paid and finished ride.',
  'Ton essai est terminé : un abonnement de 30 jours est nécessaire pour de nouvelles courses en ville.': 'Your trial is over: a 30-day subscription is needed for new rides in town.',
  'Ton essai est terminé : un abonnement de {price} pour 30 jours est nécessaire pour de nouvelles courses en ville.': 'Your trial is over: a subscription of {price} for 30 days is needed for new rides in town.',
  'Essai gratuit': 'Free trial',
  'Abonnement de 30 jours': '30-day subscription',
  'Abonnement de 30 jours ({price})': '30-day subscription ({price})',
  'Prendre 30 jours d’abonnement': 'Take 30 days of subscription',
  'Prendre 30 jours d’abonnement ({price})': 'Take 30 days of subscription ({price})',
  'Aucun abonnement n’est demandé pour le moment : il n’y a rien à payer.': 'No subscription is asked for now: there is nothing to pay.',
  'C’est en pause pour le moment. Ton argent reste sur ton compte : réessaie plus tard.': 'This is on hold for now. Your money stays in your account: try again later.',
  'Le VIP est en pause pour le moment. Le partagé reste ouvert, pour 3 personnes au plus.':
      'VIP is on hold for now. Shared rides stay open, for 3 people at most.',
  'Les courses en ville sont en pause pour le moment. Réessaie plus tard.': 'Rides in town are on hold for now. Try again later.',
  'en pause pour le moment': 'on hold for now',
  'Les voyages sont en pause pour le moment. Les places déjà réservées restent valables. Réessaie plus tard.': 'Trips between towns are on hold for now. Seats already booked stay valid. Try again later.',
  'Les nouveaux comptes sont en pause pour le moment. Réessaie plus tard. Si tu as déjà un compte, connecte-toi.': 'New accounts are on hold for now. Try again later. If you already have an account, sign in.',
  '1 jour': '1 day',
  '{days} jours': '{days} days',
  // Founder, 22 December 2026: times calculated from the places of the list.
  'Le temps de route ne peut pas être calculé pour l’instant. Réessaie dans un moment.':
      'The driving time cannot be calculated right now. Try again in a moment.',
  'Un lieu n’est plus dans la liste. Choisis-le à nouveau.': 'A place is no longer in the list. Choose it again.',
  'Aucune route ne relie deux de ces lieux. Choisis un autre lieu.': 'No road joins two of these places. Choose another place.',
  '{hour} h {minutes}': '{hour}:{minutes}',
  '{minutes} min': '{minutes} min',
  '{hours} h': '{hours} h',
  '{hours} h {minutes}': '{hours} h {minutes}',
  'Choisis chaque lieu dans la liste.': 'Choose each place from the list.',
  'Deux arrêts qui se suivent ne peuvent pas être le même lieu.': 'Two stops in a row cannot be the same place.',
  'La précision de {place} est trop longue : raccourcis-la.': 'The details for {place} are too long: shorten them.',
  'Choisis la date et l’heure du départ.': 'Choose the departure date and time.',
  'Choisis la durée de chaque escale.': 'Choose how long each stopover lasts.',
  'Calcul des heures…': 'Working out the times…',
  'arrivée vers {at}': 'arrives around {at}',
  'arrivée vers {at} · reprise de la route {leaves}': 'arrives around {at} · back on the road {leaves}',
  'Lieu choisi': 'Place chosen',
  'près de {near} · {region}': 'near {near} · {region}',
  'Aucun lieu de la liste ne porte ce nom. Essaie une autre orthographe ou la ville la plus proche.':
      'No place in the list has this name. Try another spelling or the nearest town.',
  'gare routière, carrefour, station…': 'bus station, crossroads, petrol station…',
  'Durée de l’escale': 'Stopover length',
  'Je repars d’{place}': 'Leaving {place}',
  'Je repars de {place}': 'Leaving {place}',
  'Escale à {place} : reprise de la route vers {hour}.': 'Stopover in {place}: back on the road around {hour}.',
  '1 passager n’est pas encore monté. Partir quand même ?': '1 passenger has not boarded yet. Leave anyway?',
  '{n} passagers ne sont pas encore montés. Partir quand même ?': '{n} passengers have not boarded yet. Leave anyway?',
  'Attendre': 'Wait',
  'Arrivée à {place} vers {at}': 'Arriving in {place} around {at}',
  'Arrivée à {place} vers {at} (prévu {planned})': 'Arriving in {place} around {at} (planned {planned})',
  'Choisis les lieux dans la liste et l’heure du départ : Ouimoon calcule l’arrivée à chaque arrêt et la reprise de la route, avec une marge de sécurité.':
      'Choose the places from the list and the departure time: Ouimoon works out the arrival at each stop and when the trip goes on, with a safety margin.',
  'Utiliser {address} ?': 'Use {address}?',
  'C’est bien ton adresse ?': 'Is this really your address?',
  'Tu as écrit :': 'You typed:',
  'Tu voulais peut-être dire :': 'You may have meant:',
  'Garder mon adresse': 'Keep my address',
  'Corriger': 'Correct it',
  'Ton adresse :': 'Your address:',
  'Confirmée': 'Confirmed',
  'Non confirmée': 'Not confirmed',
  'Adresse e-mail non confirmée': 'Email address not confirmed',
  'Est-ce bien ton adresse ? Si elle est fausse, tu ne pourras pas retrouver ton mot de passe.':
      'Is this really your address? If it is wrong, you will not be able to recover your password.',
  'Confirmer par un code': 'Confirm with a code',
  'Changer d’adresse': 'Change address',
  'Ton adresse est confirmée.': 'Your address is confirmed.',
  'Ton adresse est changée et confirmée. Utilise-la maintenant pour te connecter.':
      'Your address is changed and confirmed. Use it to sign in from now on.',
  'Google n’a pas confirmé que c’est toi. Choisis le compte Google qui ouvre ce compte Ouimoon.':
      'Google did not confirm that it is you. Choose the Google account that opens this Ouimoon account.',
  'Mot de passe incorrect.': 'Wrong password.',
  'La façon de prouver que c’est toi a changé. Recommence.':
      'The way to prove that it is you has changed. Start again.',
  'C’est déjà l’adresse de ton compte.': 'This is already your account’s address.',
  'Ton adresse est déjà confirmée.': 'Your address is already confirmed.',
  'Cette adresse ne peut pas être utilisée. Choisis-en une autre.': 'This address cannot be used. Choose another one.',
  'Ton compte n’a pas encore d’adresse e-mail.': 'Your account has no email address yet.',
  'Ce compte fait partie de l’équipe Ouimoon, ou y est invité : ses droits suivent son adresse, qui ne se change pas ici.':
      'This account is part of the Ouimoon team, or invited to it: its rights follow its address, which cannot be changed here.',
  'C’est l’adresse où tu reçois tes codes : mot de passe oublié, numéro de retrait.':
      'This is where you receive your codes: forgotten password, withdrawal number.',
  'Vérifie qu’elle est bien écrite. Si elle est fausse, tu ne pourras ni retrouver ton mot de passe ni enregistrer un numéro de retrait.':
      'Check that it is spelled correctly. If it is wrong, you will not be able to recover your password or save a withdrawal number.',
  'Confirmer mon adresse par un code': 'Confirm my address with a code',
  'Adresse actuelle : {address}': 'Current address: {address}',
  'Nouvelle adresse e-mail': 'New email address',
  'Ton mot de passe actuel': 'Your current password',
  'Un code sera envoyé à la nouvelle adresse. Une fois changée, tes autres appareils seront déconnectés et, pour protéger ton argent, ton numéro de retrait ne pourra pas être ajouté ou changé pendant 48 heures.':
      'A code will be sent to the new address. Once it is changed, your other devices will be signed out and, to protect your money, your withdrawal number cannot be added or changed for 48 hours.',
  'Ton adresse actuelle sera prévenue du changement.': 'Your current address will be told about the change.',
  'Pour prouver que c’est toi, choisis le compte Google qui ouvre ce compte Ouimoon.':
      'To prove that it is you, choose the Google account that opens this Ouimoon account.',
  'Google n’est pas disponible ici. Écris-nous à {address}.':
      'Google is not available here. Write to us at {address}.',
  'Si l’e-mail reçu dit que l’adresse n’est pas disponible, choisis-en une autre.':
      'If the email you receive says that the address is not available, choose another one.',
  'Corriger l’adresse ou demander un autre code': 'Correct the address or ask for another code',
  'Ton adresse vient de changer. Pour protéger ton argent, ton numéro de retrait pourra être ajouté ou changé à partir du {when}. Si tu en as déjà un, tes retraits vers lui continuent.':
      'Your address has just changed. To protect your money, your withdrawal number can be added or changed from {when}. If you already have one, your withdrawals to it go on.',
  // K82 (audit of 21 December 2026): « Urgence » tells the team.
  'L’équipe Ouimoon n’est pas encore prévenue : pas de réponse. On réessaie tout seul. N’attends pas : appelle un des numéros ci-dessus.':
      'The Ouimoon team has not been told yet: no answer. We keep trying by ourselves. Do not wait: call one of the numbers above.',
  'L’équipe Ouimoon n’est pas prévenue : tu n’es plus connecté. Appelle un des numéros ci-dessus.':
      'The Ouimoon team has not been told: you are signed out. Call one of the numbers above.',
  'Beaucoup d’appuis en peu de temps : attends un peu avant de prévenir encore l’équipe. En danger, appelle un des numéros ci-dessus.':
      'Many touches in a short time: wait a little before telling the team again. In danger, call one of the numbers above.',
  'L’équipe Ouimoon n’est pas prévenue : pas de réponse. Appelle un des numéros ci-dessus, puis réessaie.':
      'The Ouimoon team has not been told: no answer. Call one of the numbers above, then try again.',
  'L’équipe Ouimoon n’a pas été prévenue : ce trajet n’est plus en cours. En danger, appelle un des numéros ci-dessus.':
      'The Ouimoon team was not told: this trip is no longer under way. In danger, call one of the numbers above.',
  'On prévient l’équipe Ouimoon…': 'Telling the Ouimoon team…',
  'L’équipe Ouimoon est prévenue ({hour}).': 'The Ouimoon team has been told ({hour}).',
  'Elle a reçu ta position.': 'It has your location.',
  'Elle n’a pas ta position : ton téléphone ne l’a pas donnée.': 'It does not have your location: your phone did not give it.',
  'Prévenir l’équipe Ouimoon': 'Tell the Ouimoon team',
  'Réessayer de prévenir l’équipe': 'Try to tell the team again',
  'En danger, appelle d’abord un de ces numéros : Ouimoon n’envoie pas de secours. Quand tu appelles, l’équipe est prévenue en même temps. Personne d’autre n’est prévenu.':
      'In danger, call one of these numbers first: Ouimoon does not send help. When you call, the team is told at the same time. Nobody else is told.',
  'Tu peux déposer un nouveau dossier avec un autre véhicule.':
      'You can send a new application with another vehicle.',
  'Dépose un nouveau dossier avec tes propres pièces, originales et lisibles. Si tu penses que c’est une erreur, écris à l’assistance.':
      'Send a new application with your own documents, original and readable. If you think this is a mistake, write to support.',
  'Tu pourras déposer un nouveau dossier quand tu rempliras ces conditions, par exemple avec le bon permis.':
      'You will be able to send a new application once you meet these conditions, for example with the right licence.',
  'Continue avec ton autre dossier. Si tu ne le retrouves pas, écris à l’assistance.':
      'Carry on with your other application. If you cannot find it, write to support.',
  'Corrige ce qui est indiqué, puis dépose un nouveau dossier : un agent l’examinera.':
      'Correct what is listed, then send a new application: an agent will review it.',
  'Changement refusé': 'Change refused',
  'Et maintenant ?': 'What next?',
  'Ton profil actuel ne change pas.': 'Your current profile does not change.',
  'Si tu as déjà envoyé un dossier, sa décision n’a pas pu être lue. Vérifie ta connexion puis réessaie.':
      'If you have already sent an application, its decision could not be read. Check your connection, then try again.',
  'Un agent a lu ton dossier et demande une correction. Ouvre-le pour voir quoi reprendre, puis renvoie-le.':
      'An agent has read your application and asks for a correction. Open it to see what to redo, then send it again.',
  'Chauffeur : {name}': 'Driver: {name}',
  '{day} à {time}': '{day} at {time}',
  'Vérifie la plaque avant de monter. Sois là à l’heure : 10 min après, le chauffeur peut te déclarer absent.':
      'Check the plate before getting in. Be there on time: 10 min later, the driver can mark you absent.',
  'à {time}': 'at {time}',
  'demain à {time}': 'tomorrow at {time}',
  'Tu as déjà une réservation à payer : paie-la ou annule-la dans « Mes réservations », puis réserve celle-ci.':
      'You already have a booking to pay for: pay it or cancel it in “My bookings”, then book this one.',
  'Sinon, tu pourras réserver {when}.': 'Otherwise, you can book {when}.',
  'Tu as réservé plusieurs fois sans payer. Tu pourras réserver de nouveau dans 24 h au plus.':
      'You booked several times without paying. You can book again within 24 h at most.',
  'Tu as réservé plusieurs fois sans payer. Tu pourras réserver de nouveau {when}.':
      'You booked several times without paying. You can book again {when}.',
  'Ton téléphone n’a pas montré ta voiture au rendez-vous. Démarre le voyage sur place, garde Ouimoon ouvert avec la position allumée et attends 10 min après l’heure prévue, puis réessaie. Si tu es déjà reparti, l’assistance décide pour cette place, 24 h après l’arrivée prévue.':
      'Your phone did not show your car at the meeting place. Start the trip there, keep Ouimoon open with your location on and wait until 10 min after the planned time, then try again. If you have already left, support decides about this seat, 24 h after the planned arrival.',
  'Recherche…': 'Searching…',
  'Voir la suite': 'See more',
  'Une fois payé, tu vois ici la voiture, sa plaque et le rendez-vous.': 'Once paid, you see the car, its plate and the meeting place here.',
  'Le chauffeur ou l’assistance t’a déclaré absent. Tu étais au rendez-vous ? Tu peux contester {until}.':
      'The driver or support marked you absent. Were you at the meeting place? You can dispute it {until}.',
  'Pour prouver que c’est toi, saisis d’abord le mot de passe de ce compte.':
      'To prove that it is you, first enter the password of this account.',
  'Choisis maintenant le compte Google à associer.': 'Now choose the Google account to link.',
  'Scanne le QR code de chaque passager, ou saisis son code à 6 chiffres : tu reçois 30 % de ta part tout de suite, le reste quand il est arrivé.': 'Scan each passenger’s QR code, or enter their 6-digit code: you receive 30% of your share at once, and the rest when they have arrived.',
  'Une part va au chauffeur quand tu montes, le reste quand tu es arrivé.': 'Part of it goes to the driver when you board, the rest when you have arrived.',
  'Payé à ton chauffeur quand tu es arrivé.': 'Paid to your driver when you have arrived.',
  'Attend ta réponse, dans Voyages : es-tu bien arrivé ?': 'Waiting for your answer, in Trips: have you arrived?',
  'Versement en attente': 'Payment pending',
  'Payé par tes clients, pas encore dans tes gains.': 'Paid by your passengers, not in your earnings yet.',
  '{driverXaf} F en attente de versement': '{driverXaf} F pending',
  'Payé : {driverXaf} F en attente de versement': 'Paid: {driverXaf} F pending',
  '{mode} · versés dès que ton client confirme l’arrivée.': '{mode} · paid as soon as your passenger confirms the arrival.',
  'Course en cours': 'Ride under way',
  '{count} courses en cours': '{count} rides under way',
  'Le délai est passé : la suite arrive dans un instant.': 'The time to answer is over: you will know in a moment.',
  'Course terminée : le délai de réponse est passé, la suite arrive dans un instant.': 'Ride finished: the time to answer is over, you will know in a moment.',
  'Versé dès que ton client confirme l’arrivée.': 'Paid as soon as your passenger confirms the arrival.',
  'Versé dès que chaque client confirme son arrivée.': 'Paid as soon as each passenger confirms their arrival.',
  'Course terminée': 'Ride finished',
  '{count} courses terminées': '{count} finished rides',
  'Attend la réponse de ton client, {until} au plus tard.': 'Waiting for your passenger’s answer, {until} at the latest.',
  'Attendent la réponse de tes clients.': 'Waiting for your passengers’ answers.',
  'Course chez l’assistance': 'Ride with support',
  '{count} courses chez l’assistance': '{count} rides with support',
  'Attend la décision de l’assistance.': 'Waiting for support’s decision.',
  'Attendent la décision de l’assistance.': 'Waiting for support’s decision.',
  'Voyages en cours': 'Trips under way',
  'Versé à l’arrivée des passagers.': 'Paid when the passengers arrive.',
  'Arrivé · {driverXaf} F reçus': 'Arrived · {driverXaf} F received',
  'Arrivé · ta part a été reprise après la décision de l’assistance': 'Arrived · your share was taken back after support’s decision',
  'Absent · ta part a été reprise après la décision de l’assistance': 'Absent · your share was taken back after support’s decision',
  'Arrivé · {rest} F bloqués jusqu’à sa réponse, {time} au plus tard sauf problème': 'Arrived · {rest} F held until they answer, {time} at the latest unless there is a problem',
  'À bord · {advance} F reçus, {rest} F à l’arrivée': 'On board · {advance} F received, {rest} F on arrival',
  'Es-tu bien arrivé ? Ton chauffeur attend ta réponse.': 'Have you arrived? Your driver is waiting for your answer.',
  'Merci ! Ton chauffeur est payé.': 'Thank you! Your driver has been paid.',
  'Aucun abonnement n’est demandé pour les voyages. Ouimoon garde 10 % du prix. Tu reçois 30 % de ta part quand le passager monte, le reste quand il est arrivé.': 'No subscription is needed for trips. Ouimoon keeps 10% of the price. You receive 30% of your share when the passenger boards, the rest when they have arrived.',
  'N’écris ni numéro, ni lien, ni adresse e-mail : décris seulement le lieu.': 'Do not write a number, a link or an e-mail address: only describe the place.',
  'C’est trop tard pour changer cela : le départ est trop proche ou déjà passé.': 'It is too late to change this: the departure is too close or already past.',
  'Tu as déjà changé ce lieu plusieurs fois : il ne peut plus changer.': 'You have already changed this place several times: it can no longer change.',
  'Cette demande n’existe plus. Actualise la page.': 'This request no longer exists. Refresh the page.',
  'Lieu exact': 'Exact place',
  'Ton oui paie ton chauffeur. Un problème ? Signale-le avant.': 'Your yes pays your driver. A problem? Report it first.',
  'Ton oui paie ton chauffeur. Sans réponse ni signalement, il est payé {when}.': 'Your yes pays your driver. Without an answer or a report, they are paid {when}.',
  'Problème signalé : l’argent de ton chauffeur est bloqué, l’assistance décide. Si tout est réglé, dis que tu es arrivé.': 'Problem reported: your driver’s money is blocked, the support team decides. If all is settled, say that you have arrived.',
  'Je suis bien arrivé': 'I have arrived',
  'Tu es bien arrivé ?': 'Have you arrived?',
  'Ton chauffeur reçoit le reste de son argent tout de suite. Ensuite, tu as encore 48 h pour contester le paiement, dans Activité.': 'Your driver receives the rest of their money right away. You then still have 48 h to dispute the payment, in Activity.',
  'Pas encore': 'Not yet',
  'Où venir te chercher ?': 'Where should they pick you up?',
  'Quartier, repère, couleur du portail… Seul ton chauffeur le lit, et c’est effacé après ta montée. Il peut accepter ou refuser ; le prix ne change pas.': 'District, landmark, colour of the gate… Only your driver reads it, and it is erased after you board. They may accept or refuse; the price does not change.',
  'Aller au rendez-vous ?': 'Go to the meeting place?',
  'Ton chauffeur ne passera plus te chercher : rejoins-le au point de rendez-vous, à l’heure.': 'Your driver will no longer pick you up: join them at the meeting place, on time.',
  'J’y vais': 'I will go',
  'Ton chauffeur passe te chercher à {time}': 'Your driver picks you up at {time}',
  'Donne-lui ton code quand tu montes.': 'Give them your code when you board.',
  'Ton chauffeur t’attend ici :': 'Your driver is waiting for you here:',
  'Tu as demandé qu’il passe te chercher : {place}. En attente de sa réponse.': 'You asked to be picked up: {place}. Waiting for their answer.',
  'Il ne peut pas passer te chercher : rejoins-le au rendez-vous.': 'They cannot pick you up: join them at the meeting place.',
  'Je vais au rendez-vous': 'I will go to the meeting place',
  'Demander qu’il passe me chercher': 'Ask to be picked up',
  'À quelle heure passes-tu ?': 'What time will you be there?',
  'Rendez-vous à {place}': 'Meeting place in {place}',
  'Le lieu exact où tu attends tous tes passagers : agence, station, carrefour… Ceux qui ont payé sont prévenus.': 'The exact place where you wait for all your passengers: agency, petrol station, crossroads… Those who paid are told.',
  'Choisis une heure à venir, dans les 3 h avant le départ de {time}.': 'Choose a time still to come, within the 3 h before the {time} departure.',
  'Où retrouver tes passagers': 'Where to meet your passengers',
  'Précise le lieu exact du rendez-vous': 'Give the exact meeting place',
  'Tu passes chercher un passager à {time}': 'You pick up a passenger at {time}',
  'Demande-lui son code quand il monte.': 'Ask for their code when they board.',
  'Un passager demande que tu passes le chercher': 'A passenger asks you to pick them up',
  'J’accepte': 'I accept',
  'Je ne peux pas': 'I cannot',
  '{xaf} F bloqués pour toi': '{xaf} F held for you',
  'Tes passagers ne verront plus ta voiture et ta position sera effacée. Ils confirment leur arrivée et tu reçois le reste de ton argent ; sans réponse ni problème signalé, il arrive 4 h après.': 'Your passengers will no longer see your car and your location will be erased. They confirm their arrival and you receive the rest of your money; without an answer or a reported problem, it comes 4 h later.',
  'Préciser': 'Add details',
  'Le rendez-vous n’a pas pu être lu.': 'The meeting place could not be read.',
  'C’est trop tôt : un passager monte au plus tôt 3 h avant l’heure prévue à son arrêt.': 'It is too early: a passenger boards 3 h before the planned time at their stop at the soonest.',
  'Arrivée à confirmer': 'Arrival to confirm',
  'Trop de codes faux : cette course ne peut plus commencer. Annule-la : le client est remboursé en entier et peut en commander une autre.':
      'Too many wrong codes: this ride can no longer start. Cancel it: the client gets a full refund and can order another one.',
  'Ton profil n’a pas pu être lu. Vérifie ta connexion, puis réessaie.':
      'Your profile could not be read. Check your connection, then try again.',
  'Ton compte est actif.': 'Your account is active.',
  'Tes clients voient ton prénom. Il ne change ni ton adresse ni tes droits.':
      'Your clients see your first name. It changes neither your address nor your rights.',
  'Tes clients verront ton prénom.': 'Your clients will see your first name.',
  'Le profil n’est pas chargé. Relis-le avant de le modifier.':
      'The profile is not loaded. Read it again before you change it.',
  'Position toujours refusée. Ouvre l’onglet Conduire : la marche à suivre pour ton téléphone y est écrite.':
      'Location still refused. Open the Drive tab: the steps for your phone are written there.',
  'Tes demandes': 'Your requests',
  'Ton dossier chauffeur, tes demandes sur tes données et les prix demandés pour une course. Tes courses sont dans « Activité ».':
      'Your driver file, your requests about your data and the prices you asked for a ride. Your rides are in “Activity”.',
  'Tes demandes n’ont pas pu être lues : touche l’icône Actualiser pour réessayer.':
      'Your requests could not be read: tap the Refresh icon to try again.',
  'Aucune demande pour l’instant.': 'No requests yet.',
  'traitée': 'handled',
  'remplacée par une plus récente': 'replaced by a newer one',
  'autorisation retirée': 'authorization withdrawn',
  'Une alerte montre le mode (partagé ou VIP), les places, ta part, le temps jusqu’au client et le détour.':
      'An alert shows the mode (shared or VIP), the seats, your share, the time to the customer and the detour.',
  'À l’arrivée, touche « Terminer la course » au moment où ton client descend : ta part est versée dès que ton client confirme son arrivée.': 'At the destination, tap “Finish the ride” when your passenger gets out: your share is paid as soon as your passenger confirms their arrival.',
  'Il ne répond pas ? Ta part arrive 10 minutes après si son téléphone est au point d’arrivée, 1 h après au plus sinon. Si son téléphone est loin de l’arrivée, l’assistance décide.': 'No answer? Your share arrives 10 minutes later if their phone is at the destination, within 1 h otherwise. If their phone is far from the destination, support decides.',
  'Dans Voyages, touche « Publier un voyage » : départ, escales s’il y en a, arrivée, et l’heure du départ. Ouimoon calcule l’heure d’arrivée à chaque arrêt.':
      'In Trips, tap “Publish a trip”: departure, stopovers if any, arrival, and the departure time. Ouimoon works out the arrival time at each stop.',
  'Ton dossier n’a pas été accepté. Tu peux en commencer un nouveau dans Compte, « Devenir chauffeur ».':
      'Your file was not accepted. You can start a new one in Account, “Become a driver”.',
  'Un dossier plus récent a pris sa place.': 'A newer file has taken its place.',
  'Ce dossier est fermé. Compte, « Devenir chauffeur », montre la suite.':
      'This file is closed. Account, “Become a driver”, shows what comes next.',
  'Ta connexion n’a pas pu être confirmée. Vérifie ton réseau, puis réessaie.':
      'Your sign-in could not be confirmed. Check your network, then try again.',
  'Demandée pour ton dossier chauffeur, avant ou après son envoi : l’équipe vérifie que tu es bien la personne de ta carte nationale d’identité.':
      'Asked for your driver file, before or after you send it: the team checks that you are the person on your national ID card.',
  'À venir': 'Coming up',
  '{when} · {totalXaf} F · {outcome}': '{when} · {totalXaf} F · {outcome}',
  '« Démarrer le trajet » te guide sur la carte Ouimoon. Tu vois le prénom du client, et « Identité vérifiée » si l’équipe l’a vérifiée.':
      '“Start the trip” guides you on the Ouimoon map. You see the customer’s first name, and “Identity verified” if the team has checked it.',
  'Facultatif pour voyager. Une fois ta vidéo acceptée, ton chauffeur voit « Identité vérifiée » à côté de ton prénom pendant une course en ville, rien de plus.':
      'Optional for travelling. Once your video is accepted, your driver sees “Identity verified” next to your first name during a ride in town, nothing more.',
  'L’équipe a vérifié ta vidéo. Pendant une course en ville, ton chauffeur voit « Identité vérifiée » à côté de ton prénom.':
      'The team has checked your video. During a ride in town, your driver sees “Identity verified” next to your first name.',
  'Ta part attend la réponse de ton client, ou celle de l’assistance. Elle arrive ensuite dans « Mon argent ».':
      'Your share is waiting for your client’s answer, or support’s. It then reaches “My money”.',
  'Ta part': 'Your share',
  'Terminée, part en attente': 'Finished, share on hold',
  'Part reprise': 'Share taken back',
  'Course terminée : ta part a été reprise après la décision de l’assistance.':
      'Ride finished: your share was taken back after support’s decision.',
  'Annulée par le client': 'Cancelled by the client',
  'Client absent': 'Client did not show up',
  'Course avec {who}': 'Ride with {who}',
  '{day} · ta part {driverXaf} F · {outcome}': '{day} · your share {driverXaf} F · {outcome}',
  '{day} · aucun gain · {outcome}': '{day} · nothing earned · {outcome}',
  'Les courses que tu as conduites apparaîtront ici. Tes voyages sont dans l’onglet Voyages.':
      'The rides you have driven will appear here. Your trips are in the Trips tab.',
  'Démonstration : course simulée, sans argent réel': 'Demo: simulated ride, no real money',
  'Démonstration : le code du client est {code}': 'Demo: the client’s code is {code}',
  'Merci, je t’attends.': 'Thank you, I am waiting for you.',
  'Verrou de l’application': 'App lock',
  'Ton visage, ton empreinte ou le code du téléphone à l’ouverture': 'Your face, your fingerprint or the phone’s code when you open the app',
  'Confirme que c’est toi pour allumer le verrou.': 'Confirm it is you to turn the lock on.',
  'Confirme que c’est toi pour éteindre le verrou.': 'Confirm it is you to turn the lock off.',
  'Non confirmé : le verrou n’a pas changé.': 'Not confirmed: the lock has not changed.',
  'Ton téléphone n’a ni empreinte, ni visage, ni code. Ajoutes-en un dans ses réglages.':
      'Your phone has no fingerprint, face or code. Add one in its settings.',
  'Ouvrir Ouimoon': 'Open Ouimoon',
  'Confirme que c’est toi.': 'Confirm it is you.',
  'Ouimoon est verrouillé': 'Ouimoon is locked',
  'Utilise ton visage, ton empreinte ou le code de ton téléphone.': 'Use your face, your fingerprint or your phone’s code.',
  'Déverrouiller': 'Unlock',
  'Retirer {total} F': 'Withdraw {total} F',
  'Retrait non confirmé. Rien n’est parti : ton argent est toujours là.': 'Withdrawal not confirmed. Nothing has left: your money is still there.',
  'Le délai de paiement est passé.':
      'The time to pay has passed.',
  'Encore {time} pour payer':
      '{time} left to pay',
  'Le dossier chauffeur est momentanément indisponible. Réessaie plus tard.':
      'The driver file is unavailable for the moment. Try again later.',
  'Fait. Le reste se donne après l’envoi.':
      'Done. The rest is given after sending.',
  'Fait':
      'Done',
  '{v1} étape faite sur {v2}':
      '{v1} step of {v2} done',
  '{v1} étapes faites sur {v2}':
      '{v1} steps of {v2} done',
  'Étape {v1}, faite':
      'Step {v1}, done',
  'Dans Conduire, touche le gros bouton « Passer en ligne ». Pour t’arrêter : « Passer hors ligne ».':
      'In Drive, tap the big “Go online” button. To stop: “Go offline”.',
  'Une silhouette blanche bordée d’orange sur la carte : un client proche, hors de ton chemin. Tu peux le prendre si tu le veux.':
      'A white figure edged in orange on the map: a client nearby, off your way. You can take them if you want.',
  'Un envoi de ton dossier chauffeur reste à reprendre. Reprends-le pour connaître son résultat.':
      'A sending of your driver file was interrupted. Resume it to know its result.',
  'Mon dossier chauffeur':
      'My driver file',
  'Ton chauffeur voit seulement ton prénom ou ton surnom. Le changer ne modifie ni ton adresse ni tes droits.':
      'Your driver only sees your first name or your nickname. Changing it affects neither your address nor your rights.',
  'Ton chauffeur verra seulement ton prénom ou ton surnom.':
      'Your driver will only see your first name or your nickname.',
  'Ce trajet date de plus de 30 jours : écris à l’assistance Ouimoon.':
      'This trip is more than 30 days old: write to Ouimoon support.',
  'Tu as atteint la limite de {maxIncidentMessages} messages pour ce signalement. L’assistance Ouimoon te répondra ici.':
      'You have reached the limit of {maxIncidentMessages} messages for this report. Ouimoon support will answer you here.',
  'Cette décision est définitive : tu ne peux plus répondre ni la contester. Tu peux écrire à l’assistance Ouimoon par e-mail.':
      'This decision is final: you can no longer answer or contest it. You can write to Ouimoon support by e-mail.',
  'Cette décision est définitive : l’assistance a déjà répondu {maxIncidentDecisions} fois. Tu peux écrire à l’assistance Ouimoon par e-mail.':
      'This decision is final: support has already answered {maxIncidentDecisions} times. You can write to Ouimoon support by e-mail.',
  'Cette décision est définitive : l’assistance a clos ce signalement. Tu peux écrire à l’assistance Ouimoon par e-mail.':
      'This decision is final: support has closed this report. You can write to Ouimoon support by e-mail.',
  'Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.':
      'Dispute sent to Ouimoon support. The answer will appear in the follow-up below.',
  'L’assistance Ouimoon examine chaque contestation. Si tu as raison, tu es remboursé, au plus de ce que tu as payé. {window}':
      'Ouimoon support examines every dispute. If you are right, you are refunded, up to what you paid. {window}',
  'Ton compte n’a pas pu être lu : vérifie ta connexion, puis touche la flèche en haut à droite.':
      'Your account could not be read: check your connection, then tap the arrow at the top right.',
  'Le solde affiché n’est pas encore à jour : touche la flèche en haut à droite.':
      'The balance shown is not up to date yet: tap the arrow at the top right.',
  'Argent en sécurité : le montant n’a pas pu être lu. Touche la flèche en haut à droite.':
      'Money kept safe: the amount could not be read. Tap the arrow at the top right.',
  'Un client conteste le paiement d’un de tes trajets : attends la décision de l’assistance Ouimoon, puis reviens ici.':
      'A client is disputing the payment of one of your trips: wait for the decision of Ouimoon support, then come back here.',
  'Une opération en cours sur ton compte empêche encore sa suppression. Réessaie plus tard ou écris à l’assistance Ouimoon.':
      'Something under way on your account still prevents its deletion. Try again later or write to Ouimoon support.',
  'Pour toi':
      'For you',
  'Tu gagnes {driverXaf} F. Réponds vite.':
      'You earn {driverXaf} F. Answer quickly.',
  '+ 1 autre en attente':
      '+ 1 more waiting',
  '+ {others} autres en attente':
      '+ {others} more waiting',
  'Client hors de ton chemin · {places}':
      'Client off your way · {places}',
  'Client hors de ton chemin · {places} · à environ {km} km':
      'Client off your way · {places} · about {km} km away',
  'Arrêter le guidage':
      'Stop guidance',
  'Guidage en cours':
      'Guidance on',
  'Messages pas encore lus : nouvel essai dans un instant…':
      'Messages not read yet: trying again in a moment…',
  'Passager embarqué : {places}.':
      'Passenger on board: {places}.',
  'Passager embarqué : {places}. {advance} F pour ton carburant tout de suite, {rest} F à l’arrivée.':
      'Passenger on board: {places}. {advance} F for your fuel right away, {rest} F on arrival.',
  'Demande publiée : 1 chauffeur qui fait ce trajet est prévenu. On te prévient dès qu’un voyage y répond.':
      'Request published: 1 driver who makes this trip has been told. We will tell you as soon as a trip answers it.',
  'Demande publiée : {driversAlerted} chauffeurs qui font ce trajet sont prévenus. On te prévient dès qu’un voyage y répond.':
      'Request published: {driversAlerted} drivers who make this trip have been told. We will tell you as soon as a trip answers it.',
  'Voyage publié. La liste n’a pas pu être relue : touche la flèche en haut à droite.':
      'Trip published. The list could not be read again: tap the arrow at the top right.',
  'Mes signalements':
      'My reports',
  '1 chauffeur prévenu':
      '1 driver told',
  '{count} chauffeurs prévenus':
      '{count} drivers told',
  '{places} · {totalXaf} F · {v1}':
      '{places} · {totalXaf} F · {v1}',
  'La voiture et le rendez-vous n’ont pas pu être lus : touche la flèche en haut à droite.':
      'The car and the meeting point could not be read: tap the arrow at the top right.',
  'Départ {when} · trajet {trip} · {state} · places libres : {free} sur {seats}':
      'Departure {when} · trip {trip} · {state} · free seats: {free} of {seats}',
  'à payer':
      'to pay',
  'payée':
      'paid',
  'à bord':
      'on board',
  'Pour {places} à bord : versés quand le passager confirme son arrivée, ou 4 h après s’il ne dit rien.':
      'For {places} on board: paid when the passenger confirms the arrival, or 4 h later if they say nothing.',
  'Complet':
      'Full',
  'Places payées sans code : {seats}. Demande-le avant de partir : sans lui, tu ne reçois rien. Un passager n’est pas venu ? Démarre le voyage ici, attends 10 min après l’heure prévue, puis déclare-le absent.':
      'Paid seats without a code: {seats}. Ask for it before leaving: without it, you receive nothing. A passenger did not come? Start the trip here, wait 10 min after the planned time, then declare them absent.',
  'à {v1} de toi':
      '{v1} away',
  'Tu as gagné {driverXaf} F · {mode}':
      'You earned {driverXaf} F · {mode}',
  '{instruction}. Tu es ici : {street}':
      '{instruction}. You are on {street}',
  '{priceXaf} F payés':
      '{priceXaf} F paid',
  'Argenté':
      'Silver',
  'Bordeaux':
      'Burgundy',
  'Orange':
      'Orange',
  'Marron':
      'Brown',
  'Beige':
      'Beige',
  'Doré':
      'Gold',
  'Violet':
      'Purple',
  'Recharge faite':
      'Top-up done',
  'C’est payé':
      'Paid',
  ' · rien payé':
      ' · nothing paid',
  'Nouvelles courses, messages et demandes de voyage : Ouimoon te prévient. Les rappels sont rares, jamais la nuit.':
      'New rides, messages and trip requests: Ouimoon tells you. Reminders are rare, never at night.',
  'Environ {temps}': 'About {temps}',
  'Coche d’abord la case ci-dessus.': 'Tick the box above first.',
  'Tes offres apparaîtront ici': 'Your offers will appear here',
  'Pas assez pour ce paiement': 'Not enough for this payment',
  'Fermer cette fenêtre n’annule pas le paiement.': 'Closing this window does not cancel the payment.',
  'Ton micro est bloqué : autorise-le pour Ouimoon dans les réglages de ton téléphone, puis réessaie.':
      'Your microphone is blocked: allow it for Ouimoon in your phone settings, then try again.',
  'Ouimoon n’a pas pu ouvrir ton micro. Ferme l’application qui l’utilise, puis réessaie.':
      'Ouimoon could not open your microphone. Close the app that is using it, then try again.',
  'Le réseau est trop faible pour un appel. Écris plutôt un message.':
      'The network is too weak for a call. Write a message instead.',
  'La connexion a coupé. Tu peux rappeler.':
      'The connection dropped. You can call again.',
  'Déjà en ligne. Réessaie dans un instant.':
      'Already on a call. Try again in a moment.',
  'Attends une minute avant de rappeler, ou écris un message.':
      'Wait a minute before calling again, or write a message.',
  'Tu as appelé 6 fois pour cette course. Écris plutôt un message.':
      'You called 6 times for this ride. Write a message instead.',
  'Cet appel n’est plus possible.':
      'This call is no longer possible.',
  'Pas de réseau : l’appel n’est pas parti.':
      'No network: the call did not go through.',
  'L’appel n’est pas parti. Réessaie.':
      'The call did not go through. Try again.',
  '{who} ne peut pas répondre. Écris un message.':
      '{who} cannot answer. Write a message.',
  '{who} n’a pas répondu. Écris un message.':
      '{who} did not answer. Write a message.',
  'Appel manqué : {who}':
      'Missed call: {who}',
  'Les 5 minutes sont passées : l’appel est terminé.':
      'The 5 minutes are over: the call has ended.',
  'Appel terminé.':
      'Call ended.',
  'Appel terminé · {time}':
      'Call ended · {time}',
  'Ton client t’appelle':
      'Your rider is calling you',
  'Ton chauffeur t’appelle':
      'Your driver is calling you',
  'Touche pour répondre dans Ouimoon.':
      'Tap to answer in Ouimoon.',
  '{who} t’appelle':
      '{who} is calling you',
  'Appel':
      'Call',
  'Appeler':
      'Call',
  'Ouverture du micro…':
      'Opening the microphone…',
  '{time} · fin dans {left} s':
      '{time} · ends in {left} s',
  'Ça sonne…':
      'Ringing…',
  'Connexion…':
      'Connecting…',
  'Remettre mon micro':
      'Unmute my microphone',
  'Couper mon micro':
      'Mute my microphone',
  'Couper le haut-parleur':
      'Turn the speaker off',
  'Mettre le haut-parleur':
      'Turn the speaker on',
  'Décrocher':
      'Answer',
  'Raccrocher':
      'Hang up',
  'Appel · {time}':
      'Call · {time}',
  'Appel manqué':
      'Missed call',
  'Appel refusé':
      'Call declined',
  'Appel coupé':
      'Call dropped',
  'Appel sans réponse':
      'Call not answered',
  'L’appel passe par internet : gratuit, et jamais enregistré.':
      'The call goes over the internet: free, and never recorded.',
  'Comment ton voyage va se passer':
      'How your trip will go',
  'Les heures sur la route sont estimées.':
      'Times on the road are estimates.',
  'Tu réserves et tu paies':
      'You book and pay',
  'Tes places sont gardées 3 minutes, le temps de payer. Ton argent est mis en sécurité chez Ouimoon.':
      'Your seats are held for 3 minutes while you pay. Your money is kept safe at Ouimoon.',
  'Tu vois ensuite ton code, la plaque et le rendez-vous, et tu suis la voiture en direct.':
      'You then see your code, the plate and the meeting place, and follow the car live.',
  'Tu peux demander au chauffeur de passer te chercher : il accepte ou non.':
      'You can ask the driver to pick you up at your place: they may accept or not.',
  'La voiture arrive vers {hour}.':
      'The car arrives around {hour}.',
  'Donne ton code au chauffeur quand tu montes : il reçoit alors une première part.':
      'Give the driver your code when you get in: they then receive a first share.',
  'Sois à l’heure : 10 min après, il peut te déclarer absent, et 30 % du prix sont retenus.':
      'Be on time: 10 min later, you can be marked absent, and 30% of the price is kept.',
  'Pauses en route':
      'Breaks on the way',
  '{breaks} : environ {time} en tout.':
      '{breaks}: about {time} in all.',
  'Environ {time} sur ton trajet.':
      'About {time} on your part of the road.',
  'Tu peux descendre te détendre ou manger. Le chauffeur choisit où et quand.':
      'You can get out to relax or eat. The driver chooses where and when.',
  'Tu peux descendre te détendre. Le chauffeur choisit où et quand.':
      'You can get out to relax. The driver chooses where and when.',
  'Arrêt de {time} : tu peux descendre un moment.':
      '{time} stop: you can get out for a while.',
  'La voiture repart à {hour}, sois là avant.':
      'The car leaves again at {hour}: be back before then.',
  'Des passagers peuvent monter ou descendre.':
      'Passengers may get on or off.',
  'Dis dans l’application que tu es bien arrivé : ton chauffeur reçoit alors le reste.':
      'Say in the app that you have arrived: your driver then receives the rest.',
  'Un problème ? Signale-le tout de suite : l’assistance décide. Sans nouvelle de toi, il est payé 4 h après.':
      'A problem? Report it right away: support decides. If we do not hear from you, they are paid 4 h later.',
  'Tout t’est rendu':
      'You get everything back',
  '15 % retenus':
      '15% kept',
  '30 % retenus':
      '30% kept',
  'Jusqu’au {when}':
      'Until {when}',
  'Ensuite':
      'After that',
  'Dès maintenant':
      'From now on',
  'Si tu changes d’avis':
      'If you change your mind',
  'Une fois la voiture partie, tu ne peux plus annuler.':
      'Once the car has left, you can no longer cancel.',
  'L’argent rendu va dans ton crédit Ouimoon.':
      'Money given back goes to your Ouimoon credit.',
  'Une fois la voiture arrivée dans ta ville, ou l’heure passée, tu ne peux plus annuler.':
      'Once the car is in your town, or the time has passed, you can no longer cancel.',
  'Si ton chauffeur annule avant le départ, tout t’est rendu.':
      'If your driver cancels before departure, you get everything back.',
  'S’il n’est pas parti 1 h après l’heure prévue, annule : tout t’est rendu.':
      'If they have not left 1 h after the planned time, cancel: you get everything back.',
  'Annulation gratuite jusqu’au {when}.':
      'Free cancellation until {when}.',
  // K116: what was left in the car comes back (1 January 2027).
  'Choisis d’abord le type d’objet, en haut.': 'First choose the kind of item, above.',
  'Ton chauffeur voit seulement le type d’objet. Ce que tu écris va à l’assistance seule.':
      'Your driver only sees the kind of item. What you write goes to support alone.',
  'La recherche est gratuite, sans garantie. S’il retrouve ton objet, tu paies son trajet pour te le rapporter : tu vois le prix avant de payer.':
      'The search is free, with no guarantee. If they find your item, you pay their trip to bring it back: you see the price before paying.',
  'Décris-le, et dis où il est': 'Describe it, and say where it is',
  'L’assistance étudie ce retour, puis décide : remboursé ou payé au chauffeur.':
      'Support is looking into this return, then decides: refunded or paid to the driver.',
  'Payé à ton chauffeur quand tu as récupéré ton objet. Revient dans ton crédit s’il renonce avant de partir.':
      'Paid to your driver once you have your item back. Returned to your credit if they give up before leaving.',
  'Ton chauffeur les reçoit quand tu as récupéré ton objet. S’il renonce avant de partir, tout revient dans ton crédit Ouimoon.':
      'Your driver only receives it once you have your item back. If they give up before leaving, all of it returns to your Ouimoon credit.',
  'Retour d’un objet, {moment}': 'Return of an item, {moment}',
  'Ce paiement n’a pas servi : le prix du retour n’était plus valable, ou ton chauffeur n’était plus libre. L’argent est dans ton crédit Ouimoon.': 'This payment was not used: the price of the return had run out, or your driver was no longer free. The money is in your Ouimoon credit.',
  'Retour de l’objet': 'Returning the item',
  'Tu es arrivé au lieu de remise. Touche « Je suis arrivé ».': 'You have reached the meeting place. Tap “I have arrived”.',
  'Aucune course ne t’arrive pendant le retour de l’objet.': 'You get no ride while you return the item.',
  'Tu ne peux pas y aller ?': 'You cannot go?',
  'Ton client est remboursé en entier, et tu n’es pas payé. Garde son objet : l’assistance s’en occupe avec vous.':
      'Your client gets a full refund, and you are not paid. Keep their item: support will sort it out with you both.',
  'Non, j’y vais': 'No, I am going',
  'Renoncer': 'Give up',
  'Ton client n’est pas là ?': 'Your client is not there?',
  'L’assistance vérifie, puis décide si ton trajet est payé. Garde l’objet. Si ton client arrive, son code termine encore le retour.':
      'Support checks, then decides whether your trip is paid. Keep the item. If your client comes, their code still completes the return.',
  'J’attends encore': 'I am still waiting',
  'Il est absent': 'They are absent',
  'Un problème avec ce retour ?': 'A problem with this return?',
  'L’assistance prend la suite et décide. L’argent reste gardé, et le code de ton client termine encore le retour.':
      'Support takes over and decides. The money stays held, and your client’s code still completes the return.',
  'Prévenir l’assistance': 'Tell support',
  'Encore 1 essai.': '1 attempt left.',
  'Encore {n} essais.': '{n} attempts left.',
  'Tu es payé pour ce trajet : {money}, dès que ton client te donne son code.':
      'You are paid for this trip: {money}, as soon as your client gives you their code.',
  'Regarde sur les sièges, sous les sièges et dans le coffre.': 'Look on the seats, under the seats and in the boot.',
  'Si tu le rapportes, ton client paie ton trajet.': 'If you bring it back, your client pays your trip.',
  'Je ne l’ai pas trouvé': 'I did not find it',
  'Garde {object} à l’abri. Ton client choisit où te retrouver et paie ton trajet : tu es prévenu.':
      'Keep {object} safe. Your client chooses where to meet you and pays your trip: you will be told.',
  'Finalement, je ne l’ai pas': 'Actually, I do not have it',
  'Ton client est prévenu. Si tu le retrouves, dis-le ici.': 'Your client has been told. If you find it, say so here.',
  'Je l’ai retrouvé': 'I found it',
  'Termine ta course en cours si tu en as une, puis pars tout de suite. Tu ne reçois pas d’autre course avant la remise.':
      'Finish your current ride if you have one, then leave right away. You get no other ride until the item is handed over.',
  'Je pars': 'I am leaving',
  'Je ne peux pas y aller': 'I cannot go',
  'Voir la route': 'See the road',
  'Un problème': 'A problem',
  'Attends ton client jusqu’à {time}.': 'Wait for your client until {time}.',
  'Ton client n’est pas venu ? L’assistance décide.': 'Your client did not come? Support decides.',
  'Entrer le code du client': 'Enter the client’s code',
  'Mon client est absent': 'My client is absent',
  'L’assistance étudie ce retour, puis décide. Garde {object} en attendant.':
      'Support is looking into this return, then decides. Keep {object} meanwhile.',
  '{money} sont dans tes gains.': '{money} is in your earnings.',
  'Si tu as l’objet de ton client, garde-le à l’abri : l’assistance peut t’appeler.':
      'If you have your client’s item, keep it safe: support may call you.',
  'Payer le retour': 'Pay for the return',
  'Annuler ce retour ?': 'Cancel this return?',
  'Arrêter cette demande ?': 'Stop this request?',
  'Ton chauffeur n’est pas encore parti : tes {money} reviennent tout de suite dans ton crédit Ouimoon.':
      'Your driver has not left yet: your {money} goes back to your Ouimoon credit right away.',
  'Ton chauffeur ne rapportera pas ton objet. Tu n’as rien payé.':
      'Your driver will not bring your item back. You have paid nothing.',
  'Non, garder': 'No, keep it',
  'Annuler le retour': 'Cancel the return',
  'L’assistance prend la suite : elle te rembourse ou paie ton chauffeur. Ton argent reste gardé jusque-là.':
      'Support takes over: they refund you or pay your driver. Your money stays held until then.',
  'Retour d’un objet': 'Return of an item',
  'Ce retour n’existe plus.': 'This return no longer exists.',
  'Payer {money}': 'Pay {money}',
  'Tu es prévenu dès qu’il répond. Après 15 minutes sans réponse, l’assistance s’en occupe.':
      'You are told as soon as they answer. After 15 minutes without an answer, support takes care of it.',
  'Je n’en ai plus besoin': 'I no longer need it',
  'Où veux-tu le retrouver ? Tu vois le prix avant de payer.':
      'Where do you want to meet them? You see the price before paying.',
  'Encore 1 lieu possible.': '1 more place possible.',
  'Encore {n} lieux possibles.': '{n} more places possible.',
  'Garder le lieu choisi': 'Keep the chosen place',
  'Lieu choisi sur la carte': 'Place chosen on the map',
  '{km} km, environ {n} min de route': '{km} km, about {n} min by road',
  'Il termine son trajet en cours, puis part': 'They finish their current trip, then leave',
  'Il part dès que tu as payé': 'They leave once you have paid',
  'Prix du retour': 'Price of the return',
  'Choisir un autre lieu': 'Choose another place',
  'Il a regardé dans sa voiture. S’il le retrouve plus tard, tu es prévenu ici.':
      'They looked in their car. If they find it later, you are told here.',
  'Arrêter cette demande': 'Stop this request',
  'Il termine son trajet en cours, puis part vers toi. Tu le verras sur la carte.':
      'They finish their current trip, then come to you. You will see them on the map.',
  'Il part vers toi dès qu’il peut. Tu le verras sur la carte.':
      'They come to you as soon as they can. You will see them on the map.',
  '{money} en sécurité chez Ouimoon': '{money} safe with Ouimoon',
  'Elle décide : tu es remboursé, ou ton chauffeur est payé. Tes {money} restent gardés jusque-là.':
      'They decide: you are refunded, or your driver is paid. Your {money} stays held until then.',
  'Tu as {object} en main ? Donne ton code : le retour est terminé.':
      'You have {object} in your hands? Give your code: the return is complete.',
  'Voir les réponses de l’assistance': 'See the answers from support',
  'Ton chauffeur est payé. Merci d’avoir fait confiance à Ouimoon.': 'Your driver is paid. Thank you for trusting Ouimoon.',
  'L’assistance a réglé ce retour': 'Support settled this return',
  'Ton chauffeur est payé': 'Your driver is paid',
  'Ton chauffeur est payé. Tu n’as pas ton objet, ou tu n’es pas d’accord ? Écris à l’assistance.':
      'Your driver is paid. You do not have your item, or you disagree? Write to support.',
  'Un problème ? Écris à l’assistance': 'A problem? Write to support',
  'Il t’attend 10 minutes. Si tu n’es pas là, l’assistance décide.': 'They wait 10 minutes for you. If you are not there, support decides.',
  'Rien n’a été payé : le délai est passé, ou ton chauffeur rapporte déjà un autre objet. Réessaie dans un moment.':
      'Nothing was paid: the time has passed, or your driver is already bringing back another item. Try again in a moment.',
  '{money} payés pour le retour': '{money} paid for the return',
  'Ton chauffeur ne peut pas revenir. Tes {money} sont dans ton crédit Ouimoon.':
      'Your driver cannot come back. Your {money} is in your Ouimoon credit.',
  'L’assistance a décidé de te rembourser. Tes {money} sont dans ton crédit Ouimoon.':
      'Support decided to refund you. Your {money} is in your Ouimoon credit.',
  'Tes {money} sont dans ton crédit Ouimoon.': 'Your {money} is in your Ouimoon credit.',
  'Tu n’as rien payé.': 'You have paid nothing.',
  'Donne ton code seulement quand tu as {object} en main.': 'Give your code only once you have {object} in your hands.',
  'Sa position s’affiche dès que son téléphone l’envoie.': 'Their position shows as soon as their phone sends it.',
  'Rejoins-le vite : il peut dire que tu es absent.': 'Join them quickly: they may say that you are absent.',
  'Il t’attend jusqu’à {time}.': 'They wait for you until {time}.',
  'Ton argent est gardé par Ouimoon': 'Your money is held by Ouimoon',
  'Ton chauffeur est payé seulement quand tu as récupéré ton objet.': 'Your driver is paid only once you have your item back.',
  'S’il renonce avant de partir, tout t’est rendu.': 'If they give up before leaving, you get everything back.',
  'Comment ça se passe': 'How it works',
  'Ton chauffeur regarde dans sa voiture.': 'Your driver looks in their car.',
  'Il a ton objet ? Tu choisis où le retrouver, et tu vois le prix de son trajet.':
      'They have your item? You choose where to meet, and you see the price of their trip.',
  'Tu paies. Ton argent est gardé par Ouimoon.': 'You pay. Your money is held by Ouimoon.',
  'Il part, et tu le suis sur la carte.': 'They leave, and you follow them on the map.',
  'Tu as ton objet en main : tu donnes ton code, et il est payé.':
      'You have your item in your hands: you give your code, and they are paid.',
  'Recherche': 'Search',
  'Remis': 'Returned',
  'Étape {n} sur 4 : {name}': 'Step {n} of 4: {name}',
  'Ta position n’a pas pu être lue. Autorise-la, ou choisis un lieu.':
      'Your location could not be read. Allow it, or choose a place.',
  'Où le retrouver ?': 'Where to meet?',
  'Fais glisser la carte : ton chauffeur te rejoint au repère.': 'Drag the map: your driver meets you at the pin.',
  'Choisir ce lieu': 'Choose this place',
  'Chercher un lieu': 'Search for a place',
  'Rien trouvé pour « {text} ». Choisis le lieu sur la carte.': 'Nothing found for “{text}”. Choose the place on the map.',
  'Là où je suis': 'Where I am now',
  'Téléphone': 'Phone',
  'Sac': 'Bag',
  'Portefeuille': 'Wallet',
  'Clés': 'Keys',
  'Papiers': 'Papers',
  'Vêtement': 'Clothing',
  'Autre chose': 'Something else',
  'ton téléphone': 'your phone',
  'ton sac': 'your bag',
  'ton portefeuille': 'your wallet',
  'tes clés': 'your keys',
  'tes papiers': 'your papers',
  'ton vêtement': 'your clothing',
  'ton objet': 'your item',
  'un téléphone': 'a phone',
  'un sac': 'a bag',
  'un portefeuille': 'a wallet',
  'des clés': 'keys',
  'des papiers': 'papers',
  'un vêtement': 'a piece of clothing',
  'un objet': 'an item',
  'le téléphone': 'the phone',
  'le sac': 'the bag',
  'le portefeuille': 'the wallet',
  'les clés': 'the keys',
  'les papiers': 'the papers',
  'le vêtement': 'the clothing',
  'l’objet': 'the item',
  'Ton chauffeur regarde dans sa voiture': 'Your driver is looking in their car',
  'Ton chauffeur a {object}': 'Your driver has {object}',
  'Ton chauffeur n’a pas trouvé {object}': 'Your driver did not find {object}',
  'Retour payé : ton chauffeur va partir': 'Return paid: your driver is about to leave',
  'Ton chauffeur arrive avec {object}': 'Your driver is coming with {object}',
  'Ton chauffeur est là avec {object}': 'Your driver is here with {object}',
  'L’assistance étudie ce retour': 'Support is looking into this return',
  'Tu as récupéré {object}': 'You have {object} back',
  'Retour annulé : tu es remboursé': 'Return cancelled: you are refunded',
  'Demande terminée': 'Request closed',
  'Un client a oublié {object} dans ta voiture': 'A client left {object} in your car',
  'Tu as retrouvé {object}': 'You found {object}',
  'Tu n’as pas trouvé {object}': 'You did not find {object}',
  'Retour payé : {money} pour toi': 'Return paid: {money} for you',
  'Tu rapportes {object} à ton client': 'You are bringing {object} back to your client',
  'Remets {object} à ton client': 'Hand {object} to your client',
  'Objet remis, merci': 'Item handed over, thank you',
  'Retour annulé : ton client est remboursé': 'Return cancelled: your client is refunded',
  'Tu es prévenu dès qu’il répond': 'You are told as soon as they answer',
  'Choisis où le retrouver et vois le prix': 'Choose where to meet and see the price',
  '{money} pour le retour, à payer': '{money} for the return, to pay',
  'L’assistance peut encore t’aider': 'Support can still help you',
  'Ton code est prêt': 'Your code is ready',
  'Suis-le sur la carte': 'Follow them on the map',
  'Il t’attend': 'They are waiting for you',
  'Il t’attend jusqu’à {time}': 'They wait for you until {time}',
  'Ton argent reste gardé par Ouimoon': 'Your money stays held by Ouimoon',
  'Le retour est terminé': 'The return is complete',
  '{money} dans ton crédit Ouimoon': '{money} in your Ouimoon credit',
  'Tu n’as rien payé': 'You have paid nothing',
  'Regarde bien, puis réponds': 'Look carefully, then answer',
  'Ton client choisit le lieu et paie ton trajet': 'Your client chooses the place and pays your trip',
  'Tu peux encore changer ta réponse': 'You can still change your answer',
  'Pars dès que tu peux': 'Leave as soon as you can',
  'Dis quand tu es arrivé': 'Say when you have arrived',
  'Il te donne son code en échange': 'They give you their code in exchange',
  'L’argent reste gardé par Ouimoon': 'The money stays held by Ouimoon',
  '{money} dans tes gains': '{money} in your earnings',
  'Si tu as l’objet, garde-le à l’abri': 'If you have the item, keep it safe',
  'Ce retour vient de changer : regarde où il en est.': 'This return has just changed: see where it stands.',
  'Ouimoon a besoin de ta position pour calculer ton trajet. Autorise-la, ou va dehors si elle l’est déjà, puis réessaie.':
      'Ouimoon needs your location to work out your trip. Allow it, or go outside if it is already allowed, then try again.',
  'Tu as choisi 3 lieux, c’est le maximum. Écris à l’assistance, elle peut t’en redonner.': 'You have chosen 3 places, which is the most. Write to support: they can give you more.',
  'Trop de prix demandés pour ce retour. Écris à l’assistance, elle peut t’en redonner.': 'Too many prices asked for this return. Write to support: they can give you more.',
  'Un paiement de ce retour attend sur ton téléphone. Confirme-le, ou réessaie dans quelques minutes.': 'A payment for this return is waiting on your phone. Confirm it, or try again in a few minutes.',
  'Ton chauffeur rapporte déjà un autre objet. Réessaie dans un moment.': 'Your driver is already bringing something else back. Try again in a while.',
  'Termine d’abord l’autre retour, puis pars.': 'Finish the other return first, then go.',
  'Il arrive ? Entre son code': 'Is your client here? Enter the code',
  'Un autre lieu ? Écris à l’assistance': 'Another place? Write to support',
  'Tu as changé d’avis ? L’assistance peut relancer la demande.': 'Changed your mind? Support can start the request again.',
  'Termine d’abord ta course en cours, puis pars.': 'Finish your current ride first, then leave.',
  'Attends ton client 10 minutes avant de le dire absent.': 'Wait 10 minutes for your client before saying they are absent.',
  'Ce code ne correspond pas : demande à ton client le code affiché sur son téléphone.':
      'This code does not match: ask your client for the code shown on their phone.',
  'Trop de codes faux : l’assistance vérifie, puis décide. L’argent reste gardé.':
      'Too many wrong codes: support checks, then decides. The money stays held.',
  'Ton chauffeur ne peut pas revenir pour le moment. Écris à l’assistance, elle t’aide.':
      'Your driver cannot come back for now. Write to support, they will help you.',
  'Le trajet n’a pas pu être calculé. Réessaie dans un instant.': 'The trip could not be worked out. Try again in a moment.',
  'Ce lieu est hors de la zone de Ouimoon. Choisis-en un autre.': 'This place is outside the Ouimoon area. Choose another one.',
  'Aucune route ne mène à ce lieu. Choisis un point sur une rue.': 'No road leads to this place. Choose a point on a street.',
  'Ce lieu est trop loin de ton chauffeur. Choisis-en un plus près.':
      'This place is too far from your driver. Choose a closer one.',
};
