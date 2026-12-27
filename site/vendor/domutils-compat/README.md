# domutils compatibility wrapper

This package pins `domutils` 4.1.0 (the first release that fixes the open
Dependabot advisories) and re-exports the legacy `isTag` helper from
`domhandler` for older consumers in this dependency tree (`cheerio-select`,
`css-select` 4/5 and `renderkid`) that still import it. Upstream `domutils` 4
removed that re-export; `domutils-upstream` is the unmodified published 4.1.0
package.
