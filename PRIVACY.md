# Privacy policy

Last changed: January 1, 2027. This covers the Moneyrill iPhone app, Mac app and server.

**The people who make Moneyrill do not receive your data.** There is no Moneyrill account and no Moneyrill cloud, and the apps
contain no advertising, analytics or tracking. Your financial data stays on the Mac or server you run Moneyrill on.

## The iPhone app

The app shows what is on your own Moneyrill server, and talks only to the server whose address you enter or scan.

On the iPhone it keeps:

- the server's address and your display settings;
- a sign-in token, in the iPhone's Keychain. Your passphrase is sent to your server to sign in and is not kept.

Accounts, balances and transactions are shown, not stored. When you export your data, you choose where the file goes.

The **camera** is used only to scan the code that connects the app to your Mac; no picture is kept. The **local network** is used
only to reach your own server.

Signing out removes the sign-in token. Deleting the app removes its settings.

## The Mac app and the server

Your accounts, balances, holdings and transactions are in a database on the computer that runs Moneyrill. You can export them in
Settings → Data at any time.

## Other services

Your Moneyrill connects to these only for what you use, and each has its own privacy policy:

| Service                                                                 | When                                   | What it gets                                                                             |
| ----------------------------------------------------------------------- | -------------------------------------- | ---------------------------------------------------------------------------------------- |
| [Plaid](https://plaid.com/legal/)                                       | You connect a bank                     | Your bank sign-in and the account data you allow, under your own Plaid developer account |
| [Yahoo Finance](https://legal.yahoo.com/us/en/yahoo/privacy/index.html) | Prices are updated                     | The ticker symbols you hold, never how many or what they are worth                       |
| [Tailscale](https://tailscale.com/privacy-policy)                       | You use it to reach your Mac from away | What it needs to connect your devices; your data passes through it encrypted             |
| [GitHub](https://docs.github.com/en/site-policy/privacy-policies)       | The Mac app looks for an update        | An ordinary web request, without your financial data                                     |

If you got the app from the App Store or TestFlight, Apple may give the developer crash reports and usage numbers, as your
iPhone's settings allow, and any feedback you send through TestFlight. They hold no data from your Moneyrill server.

## The demo

The developer runs a demo server for App Review. It holds only made-up data and cannot connect a bank. Do not enter real
information there.

## Questions and changes

Ask in the [project's issues](https://github.com/betty1116/moneyrill/issues). They are public, so leave out anything personal.
Changes to this policy are made in this file, and its history shows every one.
