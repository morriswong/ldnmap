# Design check

Does the home screen tell the truth everywhere, not just in Hampstead? Run it on every new version of the design.

```
node check.mjs v2             # score a version (a few seconds); adds a row to history.json
node check.mjs v2 --places    # and place by place
node check.mjs v2 --fault=late   # plant a mistake, to prove the rules notice (late, fine, waste, silent, nopay, event, messy)
node check.mjs v2 --r=250     # a different idea of "nearby" (metres; 500 is the standard)
```

1. **Is it true?** `check.mjs`: 32 chosen places (`places.json`), 300 random ones (the same each time) and a bank holiday, every half hour of a week.
   `engine.mjs` works out the truth from the app's own rules, streets and bays. Each rule is a way to let a driver down.
2. **Does it still read well?** Look at the screen on real app maps of eight of those places: Soho, Notting Hill, Hackney, Ealing, Holloway, Romford, High Barnet, Richmond Park.
3. **Do people get it?** Five drivers, five seconds each: Can you park here now? Does it cost? When does that change? Four of five must be right.

A new version is a new `design-vN.mjs`: one function from (streets nearby, time) to the words and the day strip.
When someone finds a mistake the score missed, add the place or the rule first, see it fail, then fix the design.
