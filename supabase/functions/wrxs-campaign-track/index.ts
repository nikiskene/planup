import {db} from '../_shared/campaign-runtime.ts';
import {createTrackingHandler} from '../_shared/campaign-tracking.ts';
Deno.serve(createTrackingHandler(db));
