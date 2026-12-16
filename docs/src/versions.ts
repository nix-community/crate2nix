// The versions of the published docs. Set by flake-module.nix; without it
// (e.g. `npm run dev`) there is only the working copy, without a version.

export interface DocsVersion {
	/** The minor version, e.g. "0.16". Also the directory in the URL. */
	version: string;
	/** Not released yet, i.e. the docs of the master branch. */
	unreleased: boolean;
	/** The latest release. */
	latest: boolean;
}

const env = (name: string): string | undefined => process.env[name];

export const root = '/crate2nix';

/** All published versions, newest first. */
export const versions: DocsVersion[] = JSON.parse(env('DOCS_VERSIONS') ?? '[]');

/** The version of the docs being built. */
export const current = versions.find(({ version }) => version === env('DOCS_VERSION'));

/** Whether the docs being built are those of the current branch. */
export const isCurrentBranch = env('DOCS_IS_RELEASE') !== '1';

export const latest = versions.find(({ latest }) => latest);

export const base = current ? `${root}/${current.version}` : root;
