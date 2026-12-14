<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:101828,45:164E63,100:2563EB&height=220&section=header&text=MIDAD&fontSize=68&fontColor=FFFFFF&fontAlignY=38&desc=Your%20documents.%20Your%20workspace.&descAlignY=59&descSize=18&animation=fadeIn" width="100%" alt="Midad animated banner" />

<img src="https://readme-typing-svg.demolab.com?font=Inter&weight=600&size=21&duration=2800&pause=900&color=38BDF8&center=true&vCenter=true&width=720&lines=Write.+Edit.+Organize.;A+document+workspace+made+for+Android.;Arabic-first.+Offline-first.+Built+with+Flutter." alt="Animated Midad tagline" />

<br/>

[![Flutter](https://img.shields.io/badge/Flutter-3.50.1-02569B?logo=flutter&logoColor=white)](https://flutter.dev/)
[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://www.android.com/)
[![Dart](https://img.shields.io/badge/Dart-3.14.0-0175C2?logo=dart&logoColor=white)](https://dart.dev/)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Status](https://img.shields.io/badge/Status-Evaluation%20Release-orange)]()

**مِداد — مساحة عمل للمستندات، صُممت لتجعل الكتابة والتحرير وإدارة الملفات أسهل على Android.**

[Features](#-features) · [AI tools](#-ai-assistance) · [Architecture](#-under-the-hood) · [Build](#-build-from-source) · [Limitations](#-known-limitations)

</div>

---

## About Midad

**Midad (مِداد)** is an Arabic-first, offline-first document workspace for Android, built with Flutter. It brings everyday text editing, practical DOCX support, PDF viewing and page operations into one application.

The goal is simple: a focused workspace that respects Arabic text and RTL layouts, keeps your documents on your device, and gives you useful tools without getting in your way.

> **Current status:** 0.1.0 evaluation release. This is an actively developed project—not a claim of full Microsoft Word or Adobe Acrobat compatibility.

## ✨ Features

| Area | What you can do |
|---|---|
| **TXT editor** | Edit text, search and replace, normalize Arabic text, handle line endings and multiple encodings. |
| **DOCX editor** | Work with paragraphs, headings, basic character formatting, lists and embedded images. |
| **PDF reader** | View PDFs, select and search text, inspect outlines and thumbnails, zoom, use a night filter and enter passwords for protected files. |
| **PDF tools** | Merge files, reorder, rotate, duplicate or delete pages, and extract selected pages. |
| **Create PDFs** | Convert images to PDF and generate Arabic PDFs from text. |
| **File workspace** | Recents, favorites, rename, templates and local recovery copies. |
| **Export & share** | Export through Android's Storage Access Framework (SAF), share files and print. |
| **Personalization** | Arabic/English RTL-aware interface, dark, light and AMOLED themes. |

### Made with Arabic in mind

- RTL-aware layouts and Arabic-friendly text handling.
- Arabic normalization and search utilities.
- Support for common Arabic legacy encodings, including Windows-1256 and ISO-8859-6.
- Arabic PDF text generation.

## 🤖 AI assistance

Midad includes an optional AI Generator that can connect to a user-configured API endpoint. It is an opt-in feature: configure your own API details, then explicitly start generation.

AI capabilities and output quality depend on the selected provider and model. Do not treat generated content as verified research or professional advice without checking it.

## 🔒 Privacy-first by design

- No account, analytics or tracking.
- Document editing and recovery are local.
- No broad storage permission; file access uses Android's Storage Access Framework.
- The Android manifest includes internet access for optional AI features and online resources.
- Documents are not uploaded by the app as part of ordinary local editing. AI requests are sent to the API endpoint you configure when you choose to generate content.

## 🧱 Under the hood

The codebase is organized into focused Flutter features and reusable document engines:

- `lib/` — Flutter UI, platform bridge, local repositories and application services.
- `packages/document_core` — format-independent document contracts.
- `packages/arabic_text` — Arabic normalization, offset-preserving search and numeral utilities.
- `packages/txt_engine` — text encodings, line-ending handling and statistics.
- `packages/docx_engine` — bounded OOXML reading/writing and document range utilities.
- `android/` — Kotlin integrations for SAF, incoming intents, FileProvider and secure-window behavior.
- `docs/ADR/` — architecture decisions and their trade-offs.

## 📦 Get the APK

Open the project's **[GitHub Releases](https://github.com/elssoliman86-codesoli/File-Editor/releases)** page and download the APK asset attached to the release.

GitHub Actions also builds evaluation APK artifacts after formatting, static analysis and tests. Builds are debug-signed evaluation packages, **not production-signed Play Store releases**.

If no APK is attached to the latest release, check the [Actions tab](https://github.com/elssoliman86-codesoli/File-Editor/actions) for build artifacts or a failed workflow.

## 🛠 Build from source

The project currently targets:

- Flutter **3.50.1**
- Dart **3.14.0**
- Android API **36**
- Minimum Android SDK **24**

Clone and build:

```bash
git clone https://github.com/elssoliman86-codesoli/File-Editor.git
cd File-Editor
flutter --version
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
flutter build apk --debug
```

For platform setup, signing notes and the full build process, see **[docs/BUILD.md](docs/BUILD.md)**.

## ⚠️ Known limitations

Midad is still evolving. Some document formats and advanced editing features are only partially supported. DOCX fidelity can vary for complex layouts, embedded objects, tables and advanced Word features.

Before relying on an exported document:

1. Review the [feature report](docs/FEATURE_REPORT.md).
2. Read [known limitations](docs/KNOWN_LIMITATIONS.md).
3. Open important DOCX/PDF exports in the target application and verify the layout.

## 🗺 Project documentation

- [Build guide](docs/BUILD.md)
- [Feature report](docs/FEATURE_REPORT.md)
- [Known limitations](docs/KNOWN_LIMITATIONS.md)
- [Dependency audit](docs/DEPENDENCY_AUDIT.md)
- [Third-party licenses](THIRD_PARTY_LICENSES.md)
- [Architecture decisions](docs/ADR/)

## 🤝 Contributing

Issues, bug reports and focused pull requests are welcome. When reporting a problem, include:

- Android version and device.
- Steps to reproduce.
- Expected behavior and actual behavior.
- A sample document only if it is safe to share and contains no private information.

## 📄 License

Midad source code is distributed under the **MIT License**. See [LICENSE](LICENSE). Bundled font and third-party component licenses are documented separately in [assets/fonts/](assets/fonts/) and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

---

<div align="center">

**مِداد — اكتب أفكارك، ونظّم مستنداتك، وخلّي شغلك في مكان واحد.**

<sub>Built with Flutter · Made for Android · Designed with Arabic in mind</sub>

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:2563EB,55:164E63,100:101828&height=110&section=footer" width="100%" alt="Midad footer wave" />

</div>
