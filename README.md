<p align="center">
  <img src="docs/images/icon.png" width="128" alt="OpenBook LLM icon">
</p>

<h1 align="center">OpenBook LLM</h1>

<p align="center">
  Source-grounded research notebooks for macOS.<br>
  Chat with your own sources, get answers whose quotes are checked against them, and write in your citation style with the model you choose.
</p>

<p align="center">
  <a href="https://github.com/alexjmoore83-spec/openbook-llm/releases/latest"><b>Download for Mac (Apple Silicon)</b></a>
  &nbsp;·&nbsp; macOS 14 or later &nbsp;·&nbsp; MIT License
</p>

<p align="center">
  <img src="docs/images/home.png" alt="OpenBook LLM: your OpenBooks" width="900">
</p>

## What it does

- **OpenBooks**: one per course or research topic, with unlimited OpenBooks and unlimited sources. Each OpenBook searches only its own PDFs, Word files, web pages, Google Docs, and pasted text.
- **Many chats per OpenBook**: every chat in an OpenBook shares its sources.
- **Answers you can check**:
  - answers come only from your sources, or the app says the sources don't cover the question;
  - every claim carries a marker like [S2], and its quote is checked word for word against that source;
  - numbers missing from the cited passage, uncited sentences, and weakly supported claims are flagged.
- **Real references in your citation style**: when you add a source, OpenBook finds its publication record (DOI via Crossref, ISBN via Google Books or Open Library, or a verified title match) instead of citing a file name. Drafts use in-text citations and end with a reference list in APA 7 (default), MLA 9, Chicago author-date, Harvard, or IEEE.
- **Any model**: Claude, NVIDIA, Google AI Studio, OpenRouter, any OpenAI-compatible or Anthropic-compatible endpoint, or local models through Ollama or LM Studio. Each OpenBook can pick any model your key offers and a thinking level.
- **Gems**: reusable working instructions (APA editor, critical reviewer, literature synthesizer, or your own), switched on per OpenBook.
- **Your voice**: add your own writing samples; OpenBook measures your style, builds an editable style guide, and scores each draft against it.
- **Export**: Word (.docx, APA layout) and Google Docs.
- **Private by design**: your data stays on your Mac; API keys live in the macOS Keychain and are never exported.

<p align="center">
  <img src="docs/images/workspace.png" alt="An OpenBook with its sources, chats, and active gems" width="900">
</p>

## Install

1. Download **OpenBook-LLM-macOS-arm64.dmg** from [Releases](https://github.com/alexjmoore83-spec/openbook-llm/releases/latest).
2. Open it and drag **OpenBook LLM** onto **Applications**.
3. The first time, right-click the app in Applications and choose **Open**. The app is open source and not notarized by Apple, so macOS asks you to confirm once.
4. Click **Settings** in the sidebar. Under **Models & API Keys**, add a key (or choose Ollama or LM Studio), press **Fetch models**, and pick a model.
5. Create your first OpenBook, add sources, and ask a question.

A .zip of the same app is also attached to each release.

## Citations and references

- Choose the style for each OpenBook in **Write** (APA 7 by default). Set the default under **Settings > Writing & Citations**.
- OpenBook looks up every source when you add it. Open a source's **info** button to see the reference it found, edit any field, or press **Find reference online** (DOI, ISBN, or title and author).
- Green **Found via Crossref / Google Books / Open Library** means the record came from that service. Orange **Not verified yet** means you should check it.
- Titles are converted to the case your style requires. Check proper nouns before you submit.

## Google Drive and Google Docs

### Free, no setup

- **Add a Google Doc by link**: in Google Docs choose **Share > General access > Anyone with the link**, copy the link, then in an OpenBook choose **Sources > Add > Google Doc link**.
- **Send a draft to Google Docs**: the **Google Doc** button saves a Word file to Downloads and opens Google Drive. Drag the file in and open it with Google Docs.

### Sign in with Google (free, one-time setup of about 5 minutes)

Signing in lets OpenBook list and read your private Google Docs and create new, editable Google Docs for you. Google doesn't charge for the Drive API. Because each person's copy talks to Google directly, you register your own free "sign-in ID" once:

1. **Create a project.** Open [console.cloud.google.com/projectcreate](https://console.cloud.google.com/projectcreate), name it *OpenBook LLM*, and click **Create**. If you're offered a billing setup or free trial, skip it; it isn't needed.
2. **Turn on Google Drive access.** Open the [Google Drive API page](https://console.cloud.google.com/apis/library/drive.googleapis.com), make sure your new project is selected at the top, and click **Enable**.
3. **Describe the app.** Open [Google Auth Platform](https://console.cloud.google.com/auth/overview) and click **Get started**:
   - App name: *OpenBook LLM*; user support email: your Gmail.
   - Audience: **External** (Internal only works for Google Workspace organizations).
   - Contact email: your Gmail. Agree to the policy and click **Create**.
4. **Add yourself as a tester.** Open [Audience](https://console.cloud.google.com/auth/audience), click **Add users** under *Test users*, add your Gmail, and save.
5. **Create the sign-in ID.** Open [Clients](https://console.cloud.google.com/auth/clients), click **Create client**, choose **Desktop app**, name it *OpenBook LLM Mac*, click **Create**, then **Download JSON**.
6. **Connect OpenBook.** In the app, open **Settings > Google > Advanced**. Open the downloaded JSON in a text editor and copy its `client_id` and `client_secret` into the two fields, then click **Save and sign in**.
7. Your browser opens Google's sign-in page. Google says the app *hasn't been verified* because it's your own private project; click **Continue**, allow Drive access, and return to OpenBook.

After that, **Sources > Add > Google Docs (signed in)** lists your documents, and the **Google Doc** button creates real Google Docs.

Keep the downloaded JSON private and delete it once connected; OpenBook keeps its own copy in your Keychain.

**Building from source?** Put `{"client_id": "...", "client_secret": "..."}` in `Config/google-oauth.local.json` (gitignored) before running `scripts/build.sh`. The ID is added only to your local app, after the public .zip and .dmg are made, so it never reaches the repository or a release. Your app then shows a one-click **Sign in with Google** button.

<p align="center">
  <img src="docs/images/gems.png" alt="Gems library" width="900">
</p>

## How grounding works

1. Your question is matched against the OpenBook's passages with keyword ranking (BM25) plus Apple's on-device sentence embeddings.
2. The model receives only the top passages, labeled S1, S2, and so on, with strict rules: cite every claim, quote the evidence, never use a passage it wasn't given.
3. The app verifies each quote against the passage text, checks that numbers in each claim appear in the cited passage, and flags uncited or weakly supported sentences. Results show as green, orange, or red markers and an evidence panel.

No checker is perfect: a verified quote proves the text exists in your source, not that the model's reasoning about it is right. Read the evidence panel for anything important.

## Build from source

Needs Xcode 16 or later (SwiftUI's macros ship with Xcode; the Command Line Tools alone are not enough).

```bash
git clone https://github.com/alexjmoore83-spec/openbook-llm.git
cd openbook-llm
bash scripts/build.sh
open "build/OpenBook LLM.app"
```

`scripts/build.sh` runs the core tests (search, source isolation, PDF and Word extraction, the citation verifier, reference formatting, gems, style scoring) on generated documents, then builds the app, the .zip, and the .dmg. Set `OPENBOOK_NET_TESTS=1` to include live Crossref and ISBN lookups.

## Project layout

```
Sources/Core   storage (SQLite), extraction, chunking, search, providers, grounding verifier,
               citations and reference lookup, Google, Word export, style metrics
Sources/App    SwiftUI interface and app state
Tests          core tests on generated documents
tools          icon renderer
scripts        build script
docs/images    icon and screenshots
```

## Responsible use

OpenBook LLM is a research and writing aid. If you use it for coursework or publications, follow your institution's AI-use policy and disclose AI assistance where required.

## License

MIT. See [LICENSE](LICENSE).
