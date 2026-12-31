const repository = "https://github.com/avad-technologies/agent-tooling";
const docs = `${repository}/blob/main/docs`;

const clients = [
  {
    name: "Codex",
    description: "Skills, native plugins, user-level MCP connections, and local settings.",
  },
  {
    name: "Claude Code",
    description: "Skills, native plugins, MCP connections, and scoped configuration.",
  },
  {
    name: "Gemini CLI",
    description: "Skills, extension inventory, saved server switches, and user or project MCP connections.",
  },
  {
    name: "Kiro CLI",
    description: "Standard skill folders and native MCP connection commands.",
  },
  {
    name: "Grok Build",
    description: "Skill folders, plugin inventory, and user or project MCP connections through grok.",
  },
  {
    name: "Antigravity CLI",
    description: "Skill folders, plugin inventory, and user MCP connections through agy.",
  },
];

const sources = [
  {
    name: "T3 Code",
    state: "No registration",
    detail: "T3 has no copy of this server. A coding app can still load it from its own settings.",
  },
  {
    name: "Claude Code",
    state: "On",
    detail: "Claude has a saved definition. Check the session to see whether the server connected and which tools it offers.",
  },
  {
    name: "Grok Build",
    state: "Source only",
    detail: "Grok can inherit a definition from Claude or Cursor. Inspect Grok’s configuration to see which source it chose.",
  },
  {
    name: "Account access",
    state: "Check in app",
    detail: "Review the connector’s grants and approval rules with the provider. Signing in on one Mac does not confirm access on another.",
  },
];

function SourceExample() {
  return (
    <aside className="source-example" aria-labelledby="example-title">
      <div className="example-heading">
        <h2 id="example-title">One server, several sources</h2>
        <p>Sample settings for the <code>docs</code> MCP server</p>
      </div>
      {sources.map(({ name, state, detail }, index) => (
        <details name="source" key={name} open={index === 0}>
          <summary>
            <span>{name}</span>
            <span className="example-state">{state}</span>
          </summary>
          <p>{detail}</p>
        </details>
      ))}
      <a href="#access">How to check this Mac <span aria-hidden="true">↓</span></a>
    </aside>
  );
}

const steps = [
  {
    title: "Discover",
    detail: "See tools already installed in your clients. The first scan records what it finds without moving or installing files.",
  },
  {
    title: "Assign",
    detail: "Choose the apps or projects that should use a tool. Native plugins stay together with their bundled skills and connections.",
  },
  {
    title: "Review",
    detail: "Inspect conflicts, removals, or changes to existing configuration. Unsupported operations stay visible for manual review.",
  },
  {
    title: "Install",
    detail: "Apply supported changes through the client’s native commands or managed folders. Keep a receipt and rollback record.",
  },
];

export default function Home() {
  return (
    <>
      <a className="skip-link" href="#main">Skip to content</a>
      <header className="site-header">
        <a className="wordmark" href="#">Agent Tooling</a>
        <nav aria-label="Main navigation">
          <a href="#features">Features</a>
          <a href="#access">Access</a>
          <a href="#privacy">Your data</a>
          <a href={`${docs}/README.md`}>Documentation</a>
          <a href={repository}>GitHub</a>
        </nav>
      </header>

      <main id="main">
        <section className="hero" aria-labelledby="title">
          <div className="hero-copy">
            <p className="eyebrow">Native macOS app · Apple Silicon · macOS 26+</p>
            <h1 id="title">Your agent tools,<br />in one library.</h1>
            <p className="lead">
              See where your coding apps get their skills, plugins, and MCP
              connections. Choose which projects can use each tool and review
              changes before you install them.
            </p>
            <div className="actions">
              <a className="button" href={`${repository}/releases`}>View releases</a>
              <a className="button secondary" href={`${repository}#build-from-source`}>Build from source</a>
            </div>
            <p className="release-note">
              Signed and notarized 0.1.0 preview available for Apple Silicon and macOS 26 or later.
              The access review is in the source build.
            </p>
          </div>
          <SourceExample />
        </section>

        <section id="features" aria-labelledby="features-title">
          <div className="section-heading">
            <p className="eyebrow">Library to installation</p>
            <h2 id="features-title">See what changes before it changes.</h2>
          </div>
          <ol className="steps">
            {steps.map((step, index) => (
              <li key={step.title}>
                <span className="step-number" aria-hidden="true">0{index + 1}</span>
                <h3>{step.title}</h3>
                <p>{step.detail}</p>
              </li>
            ))}
          </ol>
          <div className="feature-notes">
            <article>
              <h3>Keep tools current</h3>
              <p>
                Follow repository sources and check for updates. Choose automatic
                installation or review by tool type. Modified copies wait for a decision.
              </p>
            </article>
            <article>
              <h3>Use another Mac</h3>
              <p>
                Optionally sync through a Git repository you control. Each Mac keeps
                its own installation state and applies its own changes.
              </p>
            </article>
            <article>
              <h3>Maintain your setup</h3>
              <p>
                Inspect configuration, review proposed fixes, and create skills with
                an installed Claude Code or Codex client.
              </p>
            </article>
          </div>
        </section>

        <section aria-labelledby="clients-title">
          <div className="section-heading">
            <p className="eyebrow">In the current source build</p>
            <h2 id="clients-title">Six coding clients, each with its own settings</h2>
          </div>
          <div className="client-grid">
            {clients.map((client) => (
              <article className="client-card" key={client.name}>
                <h3>{client.name}</h3>
                <p>{client.description}</p>
              </article>
            ))}
          </div>
          <p className="support-note">
            Install and sign in to clients separately. Grok Build, Antigravity CLI,
            the updated Gemini integration, and Apps → Access are unreleased.
            The 0.1.0 download predates these changes.
            See the <a href={`${docs}/compatibility.md`}>compatibility notes</a>.
          </p>
        </section>

        <section id="access" className="privacy" aria-labelledby="access-title">
          <div>
            <p className="eyebrow">Apps → Access</p>
            <h2 id="access-title">Where did this tool come from?</h2>
          </div>
          <div className="privacy-copy">
            <p>
              On a new Mac, choose <strong>Review tool access before setup</strong>.
              If you already have a library, open <strong>Apps → Access</strong>.
              Choose a scope and select <strong>Check this Mac</strong>.
            </p>
            <p>
              Compare T3 Code registrations with local client settings. Review Claude
              Duet, Grok Bot, Dot, Gemini, and Antigravity separately. The check
              starts no servers and makes no account requests. Verify current
              grants in the provider’s app and macOS Privacy &amp; Security.
            </p>
            <a href={`${docs}/tool-access.md`}>Read the access guide →</a>
          </div>
        </section>

        <section id="privacy" className="privacy" aria-labelledby="privacy-title">
          <div>
            <p className="eyebrow">Your data</p>
            <h2 id="privacy-title">A local workspace.<br />Optional online features.</h2>
          </div>
          <div className="privacy-copy">
            <p>
              Agent Tooling keeps its workspace in your Mac’s Application Support
              folder. Local use requires no GitHub account or sync repository.
              Credentials remain with their owning client, account, or keychain.
            </p>
            <p>
              Catalog discovery, updates, sync, and assistant requests contact the
              services you choose. Assistant features use your installed client’s
              account and permissions.
            </p>
            <a href={`${repository}/blob/main/apps/agent-tooling-macos/README.md`}>Read the app guide →</a>
          </div>
        </section>
      </main>

      <footer>
        <p>Agent Tooling</p>
        <div>
          <a href={`${repository}/issues`}>Report an issue</a>
          <a href={`${docs}/third-party-reuse-2026-09.md`}>Third-party components</a>
          <a href={`${docs}/macos-app-release.md`}>Release guide</a>
        </div>
      </footer>
    </>
  );
}
