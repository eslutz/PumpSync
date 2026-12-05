# App Store Submission Evidence

The app connects directly to Tandem. For tester acceptance, use the [beta acceptance checklist](beta-acceptance.md).

Use the [CI and release pipeline guide](../ci-and-release.md#current-pipeline) to choose the distribution workflow. Start **PumpSync Internal TestFlight** for a build that goes to Internal Testers. Start **PumpSync Release Candidate** for a production archive that you can manually promote to external TestFlight or submit for App Review.

- `creative-assets/`: product page header and search results images for App Store Connect, with the script that renders them.
- `accessibility-labels.md`: the accessibility labels claimed in App Store Connect, common task matrix, and manual validation checklist for iPhone and iPad.
- [Product page screenshots](listing-screenshots/README.md)
- [App Review walkthrough](app-review/README.md)

## Territories

Offer PumpSync in the App Store territories where Tandem sells pumps and Tandem Source is available: Australia, Austria, Belgium, Canada, Czech Republic, Denmark, Finland, France, Germany, Ireland, Israel, Italy, Luxembourg, Netherlands, New Zealand, Norway, Portugal, Saudi Arabia, Slovakia, South Africa, Spain, Sweden, Switzerland, United Kingdom and United States. The app detects each account's Tandem Source region (US or EU) at sign-in, so a territory needs no app change. Listing in EU storefronts requires the Digital Services Act trader status in App Store Connect.
