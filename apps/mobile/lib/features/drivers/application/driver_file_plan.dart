import '../../../core/presentation/language_choice.dart';
import '../../identity/data/driver_application_models.dart';
import '../../identity/data/driver_document_models.dart';
import '../../identity/data/identity_video_models.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// One short step of the path (K94): one thing to do per screen.
enum FileTask {
  car, photos, identity, licence, papers, video;

  String get title => switch (this) {
    FileTask.car => tr('Ta voiture'),
    FileTask.photos => tr('Photo de ta voiture'),
    FileTask.identity => tr('Ta carte d’identité'),
    FileTask.licence => tr('Ton permis de conduire'),
    FileTask.papers => tr('Papiers de la voiture'),
    FileTask.video => tr('Ta vidéo d’identité'),
  };

  static FileTask of(String code) => switch (code) {
    'IDENTITY' => FileTask.identity,
    'DRIVING_LICENCE' => FileTask.licence,
    identityVideoItem => FileTask.video,
    _ when vehicleFieldNames.contains(code) => FileTask.car,
    _ when vehiclePhotoViews.contains(code) => FileTask.photos,
    _ => FileTask.papers,
  };
}

/// Something the file still lacks, or that the team sent back.
class FileItem {
  const FileItem(this.code, this.label, {this.toCorrect = false, this.reasonCode});
  final String code, label;
  final bool toCorrect;
  /// Why the team sent it back, in its own code (see decisionReasonLabel).
  final String? reasonCode;
  FileTask get task => FileTask.of(code);
}

Map<String, String> get vehicleFieldLabels => {'brand': tr('Marque'), 'model': tr('Modèle'), 'year': tr('Année'), 'color': tr('Couleur'),
    'registration': tr('Immatriculation'), 'authorizedTotalCapacity': tr('Capacité totale autorisée'),
    'offeredPassengerSeats': tr('Places passagers proposées'), 'usageRight': tr('Droit d’utiliser le véhicule')};

/// What a driver's file asks now, worked out from what the server says: the few steps before the sending ([tasks]), and
/// what may follow ([later]). It decides nothing: the server checks the same rule when the file is sent.
class DriverFilePlan {
  DriverFilePlan({required this.before, required this.vehicle, this.views, this.requirements, this.video,
      this.hasPhotos = true, this.hasDocuments = true, this.hasVideo = true, List<DecisionView>? decisions}) {
    final last = decisions == null || decisions.isEmpty ? null : decisions.last;
    final sentBack = {
      if (last?.action == 'request_correction')
        for (final r in last!.reviews) if (r.toCorrect) r.code: r,
    };
    // The vehicle first, then its photos, the documents and the video: the order of the path.
    missing = List.unmodifiable([
      for (final name in vehicle.missing) FileItem(name, vehicleFieldLabels[name] ?? name),
      for (final v in views ?? const <PhotoViewStatus>[])
        if (!v.received) FileItem(v.view, vehiclePhotoLabels[v.view]!)
        // Another photo sent since the decision answers it.
        else if (sentBack[v.view] != null && sentBack[v.view]!.fileId == v.fileId)
          FileItem(v.view, vehiclePhotoLabels[v.view]!, toCorrect: true, reasonCode: sentBack[v.view]!.reasonCode),
      for (final r in _sorted(requirements ?? const []))
        if ((r.established || r.documentId != null) && r.needsUpload)
          FileItem(r.code, r.document, toCorrect: r.reviewState == 'to_correct',
              reasonCode: r.reviewState == 'to_correct' ? sentBack[r.code]?.reasonCode : null),
      if (video != null && !video!.provided)
        FileItem(identityVideoItem, tr('Vidéo avec ta carte d’identité'), toCorrect: video!.refused, reasonCode: video!.reasonCode),
    ]);
  }

  final List<String> before;
  final VehicleData vehicle;
  final List<PhotoViewStatus>? views;
  final List<RequirementView>? requirements;
  final IdentityVideoStatus? video;
  final bool hasPhotos, hasDocuments, hasVideo;

  /// Everything the file still lacks, whenever it is asked.
  late final List<FileItem> missing;

  /// Everything needed to know where the file stands was read.
  bool get known => (!hasPhotos || views != null) && (!hasDocuments || requirements != null) && (!hasVideo || video != null);

  static List<RequirementView> _sorted(List<RequirementView> all) => [
    for (final code in const ['IDENTITY', 'DRIVING_LICENCE']) ...all.where((r) => r.code == code),
    ...all.where((r) => r.code != 'IDENTITY' && r.code != 'DRIVING_LICENCE'),
  ];

  bool _asks(FileItem item) => item.toCorrect || before.contains(item.code);

  /// Whether this file can have [code] at all: a taxi paper is never asked of a private driver.
  bool _applies(String code) => switch (FileTask.of(code)) {
    FileTask.car => true,
    FileTask.photos => hasPhotos,
    FileTask.video => hasVideo,
    _ => hasDocuments && (requirements == null || requirements!.any((r) => r.code == code && (r.established || r.documentId != null))),
  };

  /// To give or to answer before the sending.
  late final List<FileItem> asked = List.unmodifiable(missing.where(_asks));
  /// Asked after the sending: nothing urgent.
  late final List<FileItem> later = List.unmodifiable(missing.where((i) => !_asks(i)));

  /// The steps before the sending, the finished ones included: their number never grows while the driver moves on.
  late final List<FileTask> tasks = List.unmodifiable(FileTask.values.where((t) =>
      before.any((code) => FileTask.of(code) == t && _applies(code)) || asked.any((i) => i.task == t)));

  List<FileItem> askedIn(FileTask task) => [for (final i in asked) if (i.task == task) i];
  bool done(FileTask task) => !unread(task) && askedIn(task).isEmpty;

  /// Where this step stands could not be read: never shown as received.
  bool unread(FileTask task) => switch (task) {
    FileTask.car => false,
    FileTask.photos => hasPhotos && views == null,
    FileTask.video => hasVideo && video == null,
    _ => hasDocuments && requirements == null,
  };

  /// What the photo step shows: the views asked before the sending, and any the team sent back.
  List<String> get viewsBefore => [
    for (final v in vehiclePhotoViews) if (before.contains(v) || asked.any((i) => i.code == v)) v,
  ];
  /// The same for the papers of the car.
  List<RequirementView> get papersBefore => [
    for (final r in requirements ?? const <RequirementView>[])
      if (FileTask.of(r.code) == FileTask.papers && (r.established || r.documentId != null) &&
          (before.contains(r.code) || asked.any((i) => i.code == r.code))) r,
  ];
}
