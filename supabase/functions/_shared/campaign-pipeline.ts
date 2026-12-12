import type { PipelineStage, Step } from './campaign-data.ts';
export function createPipeline(steps: Step[]) {
  const ids = steps.map(() => ({ ready: crypto.randomUUID(), sent: crypto.randomUUID() }));
  const stages: PipelineStage[] = ids.flatMap((id, i) => [
    { id: id.ready, name: i === 0 ? 'Ready to send' : `Send email ${i + 1}`, automatic: true },
    {
      id: id.sent,
      name: `Email ${i + 1} sent`,
      automatic: false,
      reply_policy: 'reviewed',
      ...(i < ids.length - 1
        ? { no_reply_stage_id: ids[i + 1].ready, no_reply_days: Math.max(1, steps[i + 1].delay_days) }
        : {}),
    },
  ]);
  return {
    pipeline_stages: stages,
    initial_stage_id: ids[0].ready,
    steps: steps.map((step, i) => ({
      ...step,
      id: crypto.randomUUID(),
      name: `Email ${i + 1}`,
      delay_days: 0,
      start_stage_ids: [ids[i].ready],
      sent_stage_id: ids[i].sent,
    })),
  };
}
