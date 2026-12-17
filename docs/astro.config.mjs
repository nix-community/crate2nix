import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import { readdirSync } from 'node:fs';
import { base, isCurrentBranch } from './src/versions.ts';

// The sidebar must match the directories of the docs. Releases can have
// others than the current branch: leave out or add those.
const withDirectories = (sidebar) => {
	const existing = readdirSync(new URL('./src/content/docs', import.meta.url), { withFileTypes: true })
		.filter((entry) => entry.isDirectory())
		.map(({ name }) => name)
		.sort();
	const listed = sidebar.flatMap(({ items = [] }) => items.map((item) => item.autogenerate.directory));
	const missing = listed.filter((directory) => !existing.includes(directory));
	const unlisted = existing.filter((directory) => !listed.includes(directory));
	if (isCurrentBranch && missing.length + unlisted.length > 0) {
		throw new Error(
			`The sidebar in astro.config.mjs doesn't match src/content/docs: no directory ${missing}; not in the sidebar: ${unlisted}`
		);
	}
	return [
		...sidebar.filter(({ items = [] }) => !items.some((item) => missing.includes(item.autogenerate.directory))),
		...unlisted.map((directory) => ({
			label: directory.replace(/^\d+_/, '').replaceAll('_', ' '),
			items: [{ autogenerate: { directory } }],
		})),
	];
};

// https://astro.build/config
export default defineConfig({
	site: 'https://nix-community.github.io',
	base,
	integrations: [
		starlight({
			title: 'crate2nix',
			social: [
				{ icon: 'github', label: 'GitHub', href: 'https://github.com/nix-community/crate2nix' },
			],
			components: {
				SiteTitle: './src/components/SiteTitle.astro',
			},
			routeMiddleware: './src/routeData.ts',
			// The docs of releases are not edited on master.
			editLink: isCurrentBranch
				? { baseUrl: 'https://github.com/nix-community/crate2nix/edit/master/docs/' }
				: {},
			sidebar: withDirectories([
				{
					label: 'Home',
					link: '/',
				},
				{
					label: 'Getting Started',
					items: [{ autogenerate: { directory: '10_getting_started' } }],
				},
				{
					label: 'Generating',
					items: [{ autogenerate: { directory: '20_generating' } }],
				},
				{
					label: 'Building',
					items: [{ autogenerate: { directory: '30_building' } }],
				},
				{
					label: 'Configuring Crates',
					items: [{ autogenerate: { directory: '32_configuring' } }],
				},
				{
					label: 'Toolchains',
					items: [{ autogenerate: { directory: '35_toolchains' } }],
				},
				{
					label: 'Testing & Checks',
					items: [{ autogenerate: { directory: '37_testing' } }],
				},
				{
					label: 'External Sources',
					items: [{ autogenerate: { directory: '40_external_sources' } }],
				},
				{
					label: 'Proposals',
					items: [{ autogenerate: { directory: '45_proposals' } }],
				},
				{
					label: 'Contributing',
					items: [{ autogenerate: { directory: '50_contributing' } }],
				},
				{
					label: 'Design & Background',
					items: [{ autogenerate: { directory: '70_design' } }],
				},
				{
					label: 'Reference',
					items: [{ autogenerate: { directory: '90_reference' } }],
				},
			]),
		}),
	],
});
