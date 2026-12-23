# CareerMate

**A Flutter job-matching app that shows seekers why a job fits, and takes them from application to interview.**

CareerMate serves two kinds of user from one codebase. Job seekers see roles ranked by how many of the required skills they have, apply with a stored CV and prepare for interviews. Employers post jobs, compare applicants and schedule interviews. Firebase provides accounts, data and notifications.

**Status:** working prototype. The main flows are implemented for both roles; there are no automated tests, and the [known limitations](#known-limitations) need attention before real users.

**Stack:** Flutter · Dart · GetX · Firebase Auth · Cloud Firestore · Cloud Messaging · Cloud Functions (Node.js 22) · JSearch API

[Screenshots](#screenshots) · [Features](#features) · [Architecture](#architecture) · [Matching](#how-matching-works) · [Engineering decisions](#engineering-decisions) · [Setup](#setup) · [Limitations](#known-limitations)

## Screenshots

Taken from the running app with a test account.

<table>
<tr>
<td align="center" width="25%"><img src="docs/screenshots/home.png" alt="Home screen with the best match" width="200"><br><em>Best match and new jobs</em></td>
<td align="center" width="25%"><img src="docs/screenshots/jobs.png" alt="Job list with match percentages" width="200"><br><em>Ranked jobs with filters</em></td>
<td align="center" width="25%"><img src="docs/screenshots/job-detail.png" alt="Job detail with matched and missing skills" width="200"><br><em>Matched and missing skills</em></td>
<td align="center" width="25%"><img src="docs/screenshots/my-jobs.png" alt="Tracked jobs" width="200"><br><em>Job tracker</em></td>
</tr>
<tr>
<td align="center" width="25%"><img src="docs/screenshots/interview-prep.png" alt="Interview preparation checklist" width="200"><br><em>Interview preparation</em></td>
<td align="center" width="25%"><img src="docs/screenshots/alerts.png" alt="Alerts list" width="200"><br><em>In-app alerts</em></td>
<td align="center" width="25%"><img src="docs/screenshots/profile.png" alt="Profile with completion bar" width="200"><br><em>Profile and CV</em></td>
<td align="center" width="25%"><img src="docs/screenshots/sign-up.png" alt="Create account form" width="200"><br><em>Account creation</em></td>
</tr>
</table>

<details>
<summary>Onboarding</summary>

<img src="docs/screenshots/onboarding-match.png" alt="Onboarding: jobs that fit your skills" width="200"> <img src="docs/screenshots/onboarding-skills.png" alt="Onboarding: know what to learn next" width="200"> <img src="docs/screenshots/onboarding-track.png" alt="Onboarding: track every application" width="200">

The jobs shown during onboarding are illustrations.

</details>

## The problem

Job boards return long lists without explaining fit. A student or junior developer cannot easily tell which roles are realistic, or which missing skill is holding them back. CareerMate puts the matched and missing skills next to every job, so the score can be checked by eye and acted on.

## Features

### Job seekers

| Feature | What it does |
|---|---|
| Ranked jobs | Sorts jobs by skill match, with search plus "Remote" and "70%+ match" filters |
| Two job sources | Jobs posted by employers in the app, and external listings from the JSearch API |
| Skill gap | Lists matched and missing skills per job, and the most requested skills the user lacks |
| Applications | Sends name, contact details, skills and CV to the employer; one application per job |
| CV handling | Uploads a PDF up to 5 MB and views it inside the app |
| Tracker | Groups jobs as saved, applied, interview, hired or archived |
| Interview preparation | Builds questions from the job's skills and title, plus a checklist saved on the device |

### Employers

| Feature | What it does |
|---|---|
| Job management | Create, edit and delete postings, with skill suggestions while typing |
| Applicant review | Filter by job or status; sort by match, date or name |
| Applicant detail | Contact details, matched and missing skills, and the attached CV |
| Interview scheduling | Online, on-site or phone, with date, place or link, and a note |

Both roles sign in with email or Google and receive live in-app alerts. Push notifications are sent by Cloud Functions once those are deployed.

## Architecture

```mermaid
flowchart LR
    subgraph App["Flutter app"]
        V["Views"] --> C["GetX controllers"]
        C --> S["Services"]
        S --> P["Local preferences"]
    end
    S --> AU["Firebase Auth"]
    S --> FS[("Cloud Firestore")]
    S --> JS["JSearch API"]
    FS -->|"application created / updated"| CF["Cloud Functions"]
    CF --> FCM["Cloud Messaging"]
    FCM --> App
```

Controllers hold screen state and rules. Services are the main point of contact with Firebase and HTTP. Four controllers (user, jobs, notifications and navigation) live for the whole session and are registered in `AppBinding`; the rest belong to a screen.

### Data model

```mermaid
erDiagram
    USERS ||--o{ JOBS : posts
    USERS ||--o{ APPLICATIONS : sends
    JOBS ||--o{ APPLICATIONS : receives
    USERS ||--o{ CVS : uploads
    CVS ||--|{ CHUNKS : "split into"
    USERS ||--o{ NOTIFICATIONS : receives
    APPLICATIONS {
        string id "jobId_seekerId"
        string status "applied, interviewing, hired, rejected"
        string cvId
        timestamp interviewAt
        bool interviewConfirmed
    }
    JOBS {
        string title
        array requiredSkills
        string postedBy
    }
    CHUNKS {
        int index
        blob data
    }
```

### Application lifecycle

```mermaid
stateDiagram-v2
    [*] --> Applied: seeker applies
    Applied --> Interviewing: employer schedules
    Interviewing --> Hired
    Applied --> Rejected
    Interviewing --> Rejected
    Rejected --> Applied: employer reconsiders
```

During the interview stage, the seeker can confirm attendance and the employer can reschedule.

## How matching works

```
match % = matched required skills / all required skills × 100
```

The comparison ignores letter case and nothing else: it is a transparent rule, not a machine-learning model. A seeker can apply only when the match is above 50%, or when the job lists no skills.

External listings often have no skills field. For those, the app searches the title and description for the names in its own list of 16 skills, using word boundaries so that "Java" is not found inside "JavaScript". A listing that needs a skill outside that list will be under-described.

## Engineering decisions

**CVs are stored in Firestore, in pieces.** The project targets Firebase's free plan, where Cloud Storage was not available to it. A Firestore document holds at most 1 MB, so `CvService` splits each PDF into 700 KB chunks and rejoins them on download. It compares the number of chunks with the expected count, so an interrupted upload gives a clear error rather than a corrupt file.

**One application per job is enforced by the document ID.** Each ID is `jobId_seekerId`, and the security rules check it on create. A second attempt becomes an update, which the rules refuse.

**Each upload creates a new CV document.** Replacing a CV does not change the one attached to earlier applications.

**The job-search key is kept out of the source.** It comes from a build flag or from a Firestore document that signed-in users can read. This keeps it out of Git, though a determined user could still extract it; a server-side proxy would be the stronger design.

**External jobs load once per sign-in.** The JSearch free plan has a small monthly quota, so results are held in memory for the session.

**Notifications never block the main action.** If an alert fails to send, the application or job post still succeeds.

## Security

`firestore.rules` controls access to the data:

| Data | Who can read it | Who can change it |
|---|---|---|
| Profile | Owner | Owner |
| Job | Everyone | The employer who posted it |
| Application | The seeker and the employer | Employer: status and interview details. Seeker: attendance only |
| CV | Owner, and employers the owner has applied to | Owner |
| Notification | The recipient, or the group it was sent to | A reader can only mark it as read |

Applying adds the employer to the CV's `sharedWith` list in the same batch as the application, so the two cannot get out of step. Notifications between two people need an application that links them. Open issues are listed under limitations.

## Setup

**You need:** a Flutter SDK that provides Dart 3.13.3 or later, and a Firebase project with Email/Password and Google sign-in enabled.

```bash
git clone https://github.com/LaraibBashir/careermate.git
cd careermate
flutter pub get
```

1. Connect your own Firebase project. This regenerates `lib/firebase_options.dart`:

   ```bash
   dart pub global activate flutterfire_cli
   flutterfire configure
   ```

2. For Google sign-in on Android, add your SHA-1 key in the Firebase console, then set your web client ID as `_webClientId` in `lib/services/auth_service.dart`.

3. Publish the database rules:

   ```bash
   firebase deploy --only firestore:rules
   ```

4. Run the app. The JSearch key is optional; without it, only jobs posted in the app appear.

   ```bash
   flutter run --dart-define=JSEARCH_KEY=your_key
   ```

5. Optional push notifications. Deploying Cloud Functions requires Firebase's pay-as-you-go plan.

   ```bash
   cd functions && npm install && npm run deploy
   ```

| Problem | Likely cause |
|---|---|
| "Upload blocked by Firestore rules" | Step 3 was skipped |
| An employer cannot open the CV of an old application | The application was sent before CVs had a `sharedWith` list; add the employer's user ID to that array on the CV document |
| "JSearch key is wrong or not subscribed" | Invalid key, or no active subscription |
| Google sign-in fails on Android | SHA-1 key missing, or the client ID is from another project |

Android is the main target. Linux is not configured for Firebase.

## Project structure

```
lib/
├── controller/    GetX state and rules, one per feature
├── model/         Jobs, applications, notifications, interview guide
├── services/      Firebase Auth, Firestore, CV storage, JSearch, push
├── utils/         Colours, dates, links
└── view/          Screens (seeker, employer, auth) and shared components
functions/         Push notification triggers
firestore.rules    Access control
```

## Known limitations

- **No automated tests.** The match calculation and the chunk splitting are the first candidates.
- **The security rules have no automated tests.** They should be checked against the Firebase emulator.
- **An employer keeps access to a CV after rejecting the applicant**, because nobody is removed from the CV's `sharedWith` list.
- **Notification text is written by the app.** The rules limit who can alert whom, not what the alert says. Cloud Functions would be the stronger design.
- **Saved jobs are lost on restart**, because only applications are written to Firestore.
- **Every job is downloaded and ranked on the device**, which will not scale to a large collection.
- **External search is fixed** to the user's first skill in Karachi, then Pakistan.
- **Skill names must match exactly**, so "Node" and "Node.js" count as different skills.

## Next steps

1. Add emulator tests for the security rules.
2. Add unit tests for matching and CV chunking.
3. Store saved jobs in Firestore.
4. Normalise skill names against a taxonomy such as ESCO, then compare the current rule with text-similarity ranking on labelled data.

## Project context

Designed and built by **Laraib Bashir**, Software Engineering student at Sir Syed University of Engineering & Technology, Karachi, between 17 and 29 November 2026.

The name is shared with a university final year project that proposes a wider *web* platform with resume parsing and semantic matching. Those features are not part of this repository. The interface design for that platform is a separate project.
