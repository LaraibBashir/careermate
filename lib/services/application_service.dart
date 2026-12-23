import 'package:cloud_firestore/cloud_firestore.dart';

import '../model/application_model.dart';
import '../model/job_model.dart';
import 'auth_service.dart';
import 'user_service.dart';

/// Reads and writes the `applications` collection in Cloud Firestore.
class ApplicationService {
  ApplicationService._();

  static final _apps = FirebaseFirestore.instance.collection('applications');

  // ---- Job seeker ----

  /// The document id is jobId_seekerId, so one person can apply to one job
  /// only once (a second try is refused by the security rules).
  ///
  /// The employer is added to the CV's `sharedWith` list in the same batch,
  /// because the rules let only the owner and those employers open it.
  static Future<void> apply({
    required JobModel job,
    required String name,
    required String email,
    required List<String> skills,
    required SeekerDetails details,
  }) {
    final uid = AuthService.currentUser!.uid;
    final batch = FirebaseFirestore.instance.batch();
    batch.set(_apps.doc('${job.id}_$uid'), {
      'jobId': job.id,
      'jobTitle': job.title,
      'company': job.company,
      'seekerId': uid,
      'seekerName': name,
      'seekerEmail': email,
      'seekerSkills': skills,
      'seekerPhone': details.phone,
      'seekerLocation': details.location,
      'seekerHeadline': details.headline,
      'seekerLinkedin': details.linkedin,
      'seekerPortfolio': details.portfolio,
      'cvId': details.cvId,
      'cvName': details.cvName,
      'employerId': job.postedBy,
      'status': ApplicationStatus.applied.name,
      'appliedAt': FieldValue.serverTimestamp(),
    });
    if (details.hasCv) {
      batch.update(FirebaseFirestore.instance.collection('cvs').doc(details.cvId), {
        'sharedWith': FieldValue.arrayUnion([job.postedBy]),
      });
    }
    return batch.commit();
  }

  /// Applications sent by the signed-in job seeker.
  static Future<List<ApplicationModel>> fetchMine() async {
    final uid = AuthService.currentUser!.uid;
    final snapshot = await _apps.where('seekerId', isEqualTo: uid).get();
    return _newestFirst(snapshot.docs);
  }

  // ---- Employer ----

  /// Applications received for the signed-in employer's jobs.
  static Future<List<ApplicationModel>> fetchForEmployer() async {
    final uid = AuthService.currentUser!.uid;
    final snapshot = await _apps.where('employerId', isEqualTo: uid).get();
    return _newestFirst(snapshot.docs);
  }

  static Future<void> setStatus(String id, ApplicationStatus status) {
    return _apps.doc(id).update({
      'status': status.name,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Employer: moves the application to Interview with the meeting details.
  static Future<void> scheduleInterview(
    String id, {
    required DateTime at,
    required String mode,
    required String place,
    required String note,
  }) {
    return _apps.doc(id).update({
      'status': ApplicationStatus.interviewing.name,
      'interviewAt': Timestamp.fromDate(at),
      'interviewMode': mode,
      'interviewPlace': place,
      'interviewNote': note,
      'interviewConfirmed': false,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Job seeker: "I'll attend". The rules let the seeker change only this.
  static Future<void> confirmInterview(String id) {
    return _apps.doc(id).update({
      'interviewConfirmed': true,
      'confirmedAt': FieldValue.serverTimestamp(),
    });
  }

  // ---- Shared ----

  static List<ApplicationModel> _newestFirst(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) {
    final list = docs.map(ApplicationModel.fromFirestore).toList();
    list.sort((a, b) {
      final x = a.appliedAt?.millisecondsSinceEpoch ?? 0;
      final y = b.appliedAt?.millisecondsSinceEpoch ?? 0;
      return y.compareTo(x);
    });
    return list;
  }
}
