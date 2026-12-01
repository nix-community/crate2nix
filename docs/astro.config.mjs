import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

// https://astro.build/config
export default defineConfig({
	site: 'https://nix-community.github.io',
	base: '/crate2nix',
	integrations: [
		starlight({
			title: 'crate2nix',
			social: [
				{ icon: 'github', label: 'GitHub', href: 'https://github.com/nix-community/crate2nix' },
			],
			editLink: {
				baseUrl: 'https://github.com/nix-community/crate2nix/edit/master/docs/',
			},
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
			],
		}),
	],
});
