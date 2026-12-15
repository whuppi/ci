/// The `permissions` a check states: the GITHUB_TOKEN scopes of its rows' job.
library;

/// The scopes GitHub's workflow syntax page lists, in its own words: "Available
/// permissions and details of what each allows an action to do" (the table at
/// https://docs.github.com/en/actions/writing-workflows/workflow-syntax-for-github-actions,
/// read on 2026-12-15). A scope that page does not list is refused.
const Set<String> githubScopes = <String>{
  'actions',
  'artifact-metadata',
  'attestations',
  'checks',
  'code-quality',
  'contents',
  'copilot-requests',
  'deployments',
  'discussions',
  'id-token',
  'issues',
  'packages',
  'pages',
  'pull-requests',
  'security-events',
  'statuses',
  'vulnerability-alerts',
};

/// The levels a check may state: `read` or `write`, as the page says each
/// scope takes one of these ("write includes read").
const Set<String> permissionLevels = <String>{'read', 'write'};

/// The default `contents` level of a job with no grant of its own.
const String defaultContentsLevel = 'read';
