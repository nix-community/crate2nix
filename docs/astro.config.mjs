import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import { existsSync } from 'node:fs';
import { base, isCurrentBranch } from './src/versions.ts';

// Older versions don't have all of the directories.
const hasDirectory = ({ items }) =>
	!items ||
	items.every(({ autogenerate: { directory } }) =>
		existsSync(new URL(`./src/content/docs/${directory}`, import.meta.url))
	);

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
			sidebar: [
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
					label: 'Toolchains',
					items: [{ autogenerate: { directory: '35_toolchains' } }],
				},
				{
					label: 'External Sources',
					items: [{ autogenerate: { directory: '40_external_sources' } }],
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
			].filter(hasDirectory),
		}),
	],
});
