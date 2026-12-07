# OpenBook LLM

A native macOS app (Apple Silicon) for source-grounded research and academic writing, in the spirit of NotebookLM, with your choice of model.

- **OpenBooks**: one per course or research topic. Unlimited OpenBooks, unlimited sources each.
- **Sources stay put**: each OpenBook searches only its own PDFs, Word files, web pages, and pasted text.
- **Many chats per OpenBook**: every chat shares the OpenBook's sources.
- **Any model**: Claude by default, plus NVIDIA, Google AI Studio, OpenRouter, any custom OpenAI-compatible or Anthropic-compatible endpoint, and local models through Ollama or LM Studio. Each OpenBook can pick any model your key offers and a thinking level (off, low, medium, high).
- **Google Docs**: connect your Google account to add Google Docs as sources and to turn answers, drafts, and notes into editable Google Docs.
- **Real references in your citation style**: when you add a PDF, Word file, or web page, OpenBook finds the actual publication record (DOI via Crossref, ISBN via Google Books or Open Library, or a verified title match) instead of citing the file name. Drafts use in-text citations and end with a reference list in APA 7 (default), MLA 9, Chicago author-date, Harvard, or IEEE. Every source's reference can be checked and edited.
- **Settings in the main window**: API keys and models, Google, citation style, and data live in the sidebar's Settings page (also Command-comma).
- **Word export**: save any answer, draft, or note as a .docx in APA layout (Times New Roman 12, double spaced) with a starter reference list.
- **Built to avoid made-up answers**:
  - answers come only from your sources, or the app says the sources don't cover the question;
  - every claim carries a marker like [S2], and its quote is checked word for word against that source;
  - numbers missing from the cited passage, uncited sentences, and weakly supported claims are flagged.
- **Gems**: reusable working instructions (APA editor, critical reviewer, literature synthesizer, and your own), switched on per OpenBook.
- **Your voice**: add your own writing samples; the app measures your style, builds an editable style guide, and scores each draft against it.
- **Private by design**: your data stays on your Mac in `~/Library/Application Support/OpenBook LLM`; API keys live in the macOS Keychain and are never exported.

## Requirements

- A Mac with Apple Silicon (M1 or later), macOS 14 Sonoma or later
- An API key for a cloud provider, or Ollama / LM Studio running locally

## Install

1. Download `OpenBook-LLM-macOS-arm64.zip` from Releases and unzip it.
2. Move **OpenBook LLM.app** to Applications.
3. The first time, right-click the app and choose **Open**. The app is open source and not notarized by Apple, so macOS asks you to confirm once.
4. Open **Settings > Models**, add a key (or pick Ollama / LM Studio), press **Fetch models**, and choose a model.

The app is a single self-contained bundle: to move it to another Mac, copy it over, then use **Settings > Data > Export / Import** to bring your OpenBooks with you.

## Build from source

Needs Xcode 16 or later (SwiftUI's macros ship with Xcode; the Command Line Tools alone are not enough). The build script uses `/Applications/Xcode.app` automatically.

```bash
git clone <this repository>
cd openbook-llm
bash scripts/build.sh
open "build/OpenBook LLM.app"
```

`scripts/build.sh` runs the core tests (search, source isolation, PDF and Word extraction, the citation verifier, gems, style scoring) on synthetic documents, then builds and signs the app ad hoc.

## Connecting Google (optional)

**Free, no setup:** add a Google Doc by link (share it as "Anyone with the link"), and send drafts to Google Docs through Google Drive (the app saves a Word file and opens Drive).

**Sign in with Google:** Settings > Google > **Sign in with Google** opens Google's sign-in page in your browser. The Google Drive API is free. The button appears when your copy has a Google sign-in ID:

- **For your own build:** put `{"client_id": "...", "client_secret": "..."}` in `Config/google-oauth.local.json` (gitignored) before running `scripts/build.sh`. The ID is added only to your local app, never to the repository or the public zip.
- **Or in the app:** Settings > Google > Advanced, and paste an ID you created as below.

### Creating a Google sign-in ID (free, about 5 minutes)

OpenBook LLM talks to Google directly from your Mac with your own OAuth client, so no third-party server sees your documents.

1. In the [Google Cloud Console](https://console.cloud.google.com/), create a project.
2. Enable the **Google Drive API**.
3. Set up the **OAuth consent screen** (External, testing mode) and add your Google address as a test user.
4. Create an **OAuth client ID** of type **Desktop app**.
5. In OpenBook LLM, open **Settings > Google**, paste the client ID and secret, and press **Connect**.

Scopes requested: `drive.readonly` (to list and read your Google Docs) and `drive.file` (to create new Docs). Tokens are stored in the macOS Keychain.

## How grounding works

1. Your question is matched against the OpenBook's passages with keyword ranking (BM25) plus Apple's on-device sentence embeddings.
2. The model receives only the top passages, labeled S1, S2, and so on, with strict rules: cite every claim, quote the evidence, never use a passage it wasn't given.
3. The app verifies each quote against the passage text, checks that numbers in each claim appear in the cited passage, and flags uncited or weakly supported sentences. Results show as green, orange, or red markers and an evidence panel.

No checker is perfect: verified quotes prove the text exists in your source, not that the model's reasoning about it is right. Read the evidence panel for anything important.

## Project layout

```
Sources/Core   storage (SQLite), extraction, chunking, search, providers, grounding verifier, style metrics
Sources/App    SwiftUI interface and app state
Tests          core tests on generated documents
tools          icon renderer
scripts        build script
```

## Responsible use

OpenBook LLM is a research and writing aid. If you use it for coursework or publications, follow your institution's AI-use policy and disclose AI assistance where required.

## License

MIT. See [LICENSE](LICENSE).
