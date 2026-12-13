-- Pricing and portfolio match marvzstudio.com (migration 20261213000017)
select tests.login('quinn');
set role authenticated;
do $$
declare q jsonb; pl jsonb;
begin
  -- Explicit per-market package prices from the site
  perform tests.eq((public.quote_deal('presence', '[]', 'CA')->>'one_off_total')::numeric, 3900::numeric, 'CA Presence');
  perform tests.eq((public.quote_deal('full_house', '[]', 'UK')->>'one_off_total')::numeric, 4900::numeric, 'UK Full House');
  perform tests.eq((public.quote_deal('flagship', '[]', 'EU')->>'one_off_total')::numeric, 10900::numeric, 'EU Flagship');
  perform tests.eq((public.quote_deal('flagship', '[]', 'AU')->>'one_off_total')::numeric, 17900::numeric, 'AU Flagship');
  -- Site "nice" rounding for add-ons: 1,900 × 1.35 = 2,565 → 2,590; 390 × 0.92 = 358.8 → 340
  perform tests.eq((public.quote_deal(null, '[{"code":"online_store"}]', 'CA')->>'one_off_total')::numeric, 2590::numeric, 'CA store add-on');
  perform tests.eq((public.quote_deal(null, '[{"code":"review_booster"}]', 'EU')->>'one_off_total')::numeric, 340::numeric, 'EU review booster');
  -- Package care plan applies by default; Flagship adds AI usage monthly
  q := public.quote_deal('flagship', '[]', 'US', '40_30_30');
  perform tests.eq((q->>'monthly_total')::numeric, 249::numeric + 69, 'Flagship: Pro Care + AI usage');
  perform tests.eq((q->>'monthly_starts_month')::int, 7, 'monthly from month 7');
  perform tests.eq((q->>'bonus_value')::numeric, 1650::numeric, 'Flagship bonuses worth 1,650');
  perform tests.eq(q->>'case_study_url', 'https://marvzstudio.com/work/haras-la-alhambra/', 'case study link');
  -- Price list and portfolio for the bots
  pl := public.get_price_list('MX');
  perform tests.eq(jsonb_array_length(pl->'addons'), 21, '21 add-ons');
  perform tests.eq((pl->>'hourly_rate')::numeric, 789::numeric, 'MX hourly rate');
  perform tests.eq(jsonb_array_length(public.get_portfolio()), 50, '50 portfolio projects');
  perform tests.eq(jsonb_array_length(public.get_portfolio(p_kind => 'ordering')) > 0, true, 'filter by kind');
end $$;
select tests.expect_error($$select public.get_price_list('AE')$$, 'no price list');
reset role;
select tests.login('hunter');
set role authenticated;
select tests.expect_error($$insert into public.portfolio_projects (slug, name) values ('x', 'x')$$, 'row-level security');
reset role;
\echo '✓ site pricing tests passed'
