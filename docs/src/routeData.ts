import { defineRouteMiddleware } from '@astrojs/starlight/route-data';
import { current, latest, root } from './versions';

// Tell readers of other versions than the latest release about it.
export const onRequest = defineRouteMiddleware((context) => {
	if (!current || !latest || current.latest) return;
	const what = current.unreleased
		? `These are the docs of the unreleased crate2nix ${current.version}.`
		: `These are the docs of the old release crate2nix ${current.version}.`;
	context.locals.starlightRoute.entry.data.banner ??= {
		content: `${what} The latest release is <a href="${root}/${latest.version}/">${latest.version}</a>.`,
	};
});
