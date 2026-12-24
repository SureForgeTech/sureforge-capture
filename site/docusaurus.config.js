// @ts-check

/** @type {import('@docusaurus/types').Config} */
const config = {
  title: 'BugNarrator Docs',
  tagline: 'Narrate a testing session anywhere on your Mac. Get back filed issues and a searchable archive.',
  favicon: 'img/favicon.png',
  url: 'https://sureforgetech.github.io',
  baseUrl: '/sureforge-capture/',
  trailingSlash: true,
  organizationName: 'SureForgeTech',
  projectName: 'sureforge-capture',
  onBrokenLinks: 'throw',
  markdown: {
    hooks: {
      onBrokenMarkdownLinks: 'throw'
    }
  },
  i18n: {
    defaultLocale: 'en',
    locales: ['en']
  },
  presets: [
    [
      'classic',
      {
        docs: {
          routeBasePath: '/',
          sidebarPath: require.resolve('./sidebars.js')
        },
        blog: false,
        theme: {
          customCss: require.resolve('./src/css/custom.css')
        }
      }
    ]
  ],
  themeConfig: {
    navbar: {
      title: 'BugNarrator Docs',
      items: [
        {
          type: 'doc',
          docId: 'intro',
          label: 'Docs',
          position: 'left'
        },
        {
          href: 'https://github.com/SureForgeTech/sureforge-capture',
          label: 'GitHub',
          position: 'right'
        }
      ]
    },
    footer: {
      style: 'dark',
      links: [
        {
          title: 'Docs',
          items: [
            { label: 'Intro', to: '/' },
            { label: 'Getting Started', to: '/onboarding/getting-started' },
            { label: 'User Manual', to: '/user/user-manual' },
            { label: 'Product Spec', to: '/architecture/product-spec' }
          ]
        },
        {
          title: 'Maintainers',
          items: [
            { label: 'Release Process (Repo)', href: 'https://github.com/SureForgeTech/sureforge-capture/blob/main/docs/release/release-process.md' },
            { label: 'Roadmap History (Repo)', href: 'https://github.com/SureForgeTech/sureforge-capture/blob/main/docs/roadmap/roadmap.md' }
          ]
        }
      ],
      copyright: `Copyright © ${new Date().getFullYear()} SureForgeTech`
    }
  }
};

module.exports = config;
