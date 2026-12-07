alter table public.lgt_claims
  add column written_off_cents bigint not null default 0,
  drop constraint lgt_paid_full,
  add constraint lgt_settlement_balance check (
    written_off_cents >= 0 and
    case when status = 'paid' then received_amount_cents + written_off_cents = claimed_amount_cents
         else written_off_cents = 0 end
  );
grant update (written_off_cents) on public.lgt_claims to authenticated;

create function public.lgt_record_payment(p_id uuid, p_previous_status text, p_previous_received bigint,
  p_received bigint, p_date date, p_final boolean, p_note text)
returns void language plpgsql security invoker set search_path = '' as $$
declare
  previous public.lgt_claims%rowtype;
  saved public.lgt_claims%rowtype;
begin
  select * into previous from public.lgt_claims where id=p_id for update;
  if not found or previous.status not in ('claimed','partial')
     or previous.status is distinct from p_previous_status
     or previous.received_amount_cents is distinct from p_previous_received then
    raise exception 'Prämie wurde geändert. Bitte die Übersicht neu laden.';
  end if;
  if p_date is null or p_received is null or p_received < 0 or p_received > previous.claimed_amount_cents then
    raise exception 'Bitte Betrag und Zahlungsdatum prüfen.';
  end if;
  update public.lgt_claims set received_amount_cents=p_received, received_on=p_date, note=nullif(p_note,''),
    status=case when p_final or p_received=claimed_amount_cents then 'paid' else 'partial' end,
    written_off_cents=case when p_final then claimed_amount_cents-p_received else 0 end
    where id=p_id returning * into strict saved;
  insert into public.lgt_claim_events(claim_id,action,actor_id,details) values
    (p_id,saved.status,auth.uid(),jsonb_build_object('previous_status',previous.status,'claimed_amount_cents',saved.claimed_amount_cents,
      'received_amount_cents',p_received,'written_off_cents',saved.written_off_cents,'date',p_date,'note',p_note));
end;
$$;
revoke all on function public.lgt_record_payment(uuid,text,bigint,bigint,date,boolean,text) from public, anon;
grant execute on function public.lgt_record_payment(uuid,text,bigint,bigint,date,boolean,text) to authenticated;
