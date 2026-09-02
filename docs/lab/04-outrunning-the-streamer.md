# Outrunning the streamer

Field report: stars still stop displaying on long flights, after the
arena pressure fix in note 03. This one was not the arena. The camera
was simply faster than the generator.

## The arithmetic

Bench puts sector generation at 0.178 ms mean on the worker (0.77 ms
on a dense filament). The old streamer dispatched only from the frame
tick, at most three jobs in flight on a serial queue, so throughput
topped out near three sectors per frame, about 360 per second, no
matter what the credit allowed. A boost flight at the default view
scale of 40 pc moves at 144 pc/s, crossing 4.5 sectors per second,
and each crossing wants the leading face of the view ball: about 113
sectors for the default radius of six. That is over 500 sectors per
second of demand against 360 of supply, and the deficit only grows
with view scale. The ball eroded from the front while evicting off
the back.

The 30 second baseline soak shows the collapse in one number: it ends
with 45,948 stars live out of a ball that holds about 1.9 million.
The soak golden passed anyway, because its p99 bar was being measured
against a nearly empty sky.

## The fix

Three small changes to the same loop:

1. Pump on land. Every landing dispatches the next wanted sector
   immediately instead of waiting for the next tick, so the worker
   stays fed across the whole frame.
2. A deeper queue, sixteen jobs, so the worker never starves while
   the main actor is inside a frame.
3. The credit refill follows the backlog: the floor is the old 1.5 ms
   trickle, and above it the refill aims to clear the queue within
   four frames, capped near one core's worth per frame so a flight
   saturates the worker without hammering the machine.

## What the trace says

A per frame trace over 60 seconds of boost: wanted sector coverage
never falls below 0.81 after warmup, and every dip is the same shape,
a boundary crossing dumping the ~113 sector leading face into the
queue at once, drained in under a quarter second, faster than the
sector fade in. The missing sectors are always the farthest ahead,
never near the camera. The flight now ends with the ball full, 1.5
million stars in a dense endpoint.

Drawing the honest scene costs real GPU. Around the spawn, which sits
on the density argmax, the full ball is close to three million stars,
and mid flight the trailing fade shell adds another third of a ball;
measured frame cost p99 sits near 8.6 ms with run to run path
variance, against the old bar of 8.3 that a collapsing ball had been
sneaking under. The soak golden was re recorded: p99 bar at 10 ms
with the reasoning in its method text, and a new floor of 0.75 on
wanted sector coverage, so the claim of this note, stars keep
displaying, is now a contract the soak enforces rather than a promise
in a document.
