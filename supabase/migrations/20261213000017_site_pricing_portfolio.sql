-- =============================================================================
-- Squad CRM — pricing and portfolio match marvzstudio.com (13 Dec 2026)
--
-- Source of truth: https://marvzstudio.com/#pricing (pricing.js) and the
-- portfolio on https://marvzstudio.com (content.js). This migration:
--  * converts USD prices with the site's own rounding (nice prices: 1,590 / 569),
--    not "round to 10";
--  * sets the explicit per-market package prices published on the site;
--  * copies add-on, care-plan and package wording, categories and bonuses;
--  * quotes like the site: add-ons a package already includes are not charged
--    again, the package's care plan applies when none is picked, included AI
--    usage adds its monthly fee, rush is rounded to whole units;
--  * adds portfolio_projects (all 50 live projects) and two read RPCs for the
--    Grok bots: get_price_list(market) and get_portfolio(...).
-- Only catalogue/portfolio rows change. Leads, drafts, batches, deals and
-- every other pipeline table are untouched.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------
alter table public.catalogue_packages
  add column if not exists tagline      text,
  add column if not exists best_for     text,
  add column if not exists items        jsonb not null default '{}',   -- add-on code → qty included
  add column if not exists bonuses      text[] not null default '{}',
  add column if not exists payment_plan payment_plan not null default '50_50',
  add column if not exists featured     boolean not null default false,
  add column if not exists promise      boolean not null default false,  -- Full-House Promise
  add column if not exists case_slug    text,
  add column if not exists site_id      text;

alter table public.catalogue_addons
  add column if not exists site_id  text,
  add column if not exists category text,
  add column if not exists popular  boolean not null default false;

create table if not exists public.catalogue_bonuses (
  code        text primary key,
  name        text not null,
  description text,
  value_usd   numeric(12,2) not null default 0,
  sort        int not null default 0
);

create table if not exists public.portfolio_projects (
  slug        text primary key,
  name        text not null,
  sector      text,
  kind        text,
  tagline     text,
  description text,
  languages   text,
  tags        text[] not null default '{}',
  live_url    text,
  case_study  boolean not null default false,
  sort        int not null default 0,
  active      boolean not null default true
);

do $$
declare t text;
begin
  foreach t in array array['catalogue_bonuses', 'portfolio_projects'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_member())', t || '_read', t);
    execute format('drop policy if exists %I on public.%I', t || '_owner_write', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.is_owner()) with check (public.is_owner())',
                   t || '_owner_write', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Money: the site's "nice price" rounding (pricing.js nice()).
-- One-time prices from 300 end in 90, monthly ones in 9.
-- ---------------------------------------------------------------------------
create or replace function public.nice_price(v numeric, p_monthly boolean default false) returns numeric
language sql immutable set search_path = public as $$
  select case
    when v is null or v <= 0 then 0
    when v < 100   then greatest(9, round(v / 10) * 10 - 1)
    when v < 1000  then case when p_monthly or v < 300 then round(v / 10) * 10 - 1 else round(v / 50) * 50 - 10 end
    when v < 10000 then round(v / 100) * 100 - 10
    else round(v / 1000) * 1000 - 100
  end
$$;

create or replace function public.market_price(p_usd numeric, p_market text, p_monthly boolean) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare m public.markets;
begin
  select * into m from public.markets where code = upper(p_market);
  if m.code is null then raise exception 'Unknown market %', p_market; end if;
  if coalesce(p_usd, 0) = 0 then return 0; end if;
  if m.code = 'US' then return p_usd; end if;
  if not m.pricing_enabled or m.factor is null then
    raise exception 'Market % has no price list yet (OWNER ACTION NEEDED: Marvin sets it). Do not quote in another currency.', m.code;
  end if;
  return public.nice_price(p_usd * m.factor, p_monthly);
end $$;

create or replace function public.market_price(p_usd numeric, p_market text) returns numeric
language sql stable security definer set search_path = public as $$
  select public.market_price(p_usd, p_market, false)
$$;

-- ---------------------------------------------------------------------------
-- Catalogue data (generated from marvzstudio.com pricing.js / content.js)
-- ---------------------------------------------------------------------------
-- Add-ons: names, descriptions, categories and prices exactly as on marvzstudio.com
update public.catalogue_addons set name = 'Online store & ordering', description = 'Your products, menu, rooms or packages with photos, options and a cart. No cut of your sales, ever.', site_id = 'shop', category = 'sales', popular = true, price_usd = 1900, monthly_usd = 0, per_unit = false, sort = 1 where code = 'online_store';
update public.catalogue_addons set name = 'Online booking + no-show protection', description = 'Bookings, appointments, tours or school visits with reminders, plus an optional deposit that cuts no-shows.', site_id = 'booking', category = 'sales', popular = true, price_usd = 1200, monthly_usd = 0, per_unit = false, sort = 2 where code = 'booking_deposits';
update public.catalogue_addons set name = 'Online payments', description = 'Cards and mobile wallets. Get paid upfront for orders, stays, tours and fees. Processor fees apply.', site_id = 'qr', category = 'sales', popular = true, price_usd = 790, monthly_usd = 0, per_unit = false, sort = 3 where code = 'online_payments';
update public.catalogue_addons set name = 'Enquiries to your phone', description = 'Every order, booking or enquiry arrives on WhatsApp, already written out, so nothing gets lost.', site_id = 'whatsapp', category = 'sales', popular = false, price_usd = 490, monthly_usd = 0, per_unit = false, sort = 4 where code = 'whatsapp_enquiries';
update public.catalogue_addons set name = 'Digital gift cards & vouchers', description = 'Sell gift cards and vouchers online, delivered by email. Cash in the bank today, a customer tomorrow.', site_id = 'giftcards', category = 'sales', popular = false, price_usd = 790, monthly_usd = 0, per_unit = false, sort = 5 where code = 'gift_cards';
update public.catalogue_addons set name = 'Events & group enquiries', description = 'A page and form for events, groups, tours and open days that sends you the date, headcount and budget.', site_id = 'events', category = 'sales', popular = false, price_usd = 590, monthly_usd = 0, per_unit = false, sort = 6 where code = 'events';
update public.catalogue_addons set name = 'Local SEO + Google Business Profile', description = 'Show up on the map when people nearby search for what you offer, with a profile that gets the click.', site_id = 'seo', category = 'reach', popular = true, price_usd = 690, monthly_usd = 0, per_unit = false, sort = 7 where code = 'local_seo';
update public.catalogue_addons set name = 'Google review booster', description = 'QR codes for counters, rooms, tables and receipts that take customers straight to your Google review form. More stars, more clicks.', site_id = 'reviews', category = 'reach', popular = true, price_usd = 390, monthly_usd = 0, per_unit = false, sort = 8 where code = 'review_booster';
update public.catalogue_addons set name = 'Extra language', description = 'Reach tourists, expats and international families. Each language fully translated and ready for Google.', site_id = 'lang', category = 'reach', popular = false, price_usd = 390, monthly_usd = 0, per_unit = true, sort = 9 where code = 'extra_language';
update public.catalogue_addons set name = 'Monthly SEO', description = 'Two articles a month, ongoing tuning and a ranking report.', site_id = 'seoMo', category = 'reach', popular = false, price_usd = 0, monthly_usd = 490, per_unit = false, sort = 10 where code = 'monthly_seo';
update public.catalogue_addons set name = 'Analytics + Meta Pixel', description = 'See where customers come from and which posts and ads bring you sales.', site_id = 'analytics', category = 'reach', popular = false, price_usd = 290, monthly_usd = 0, per_unit = false, sort = 11 where code = 'analytics';
update public.catalogue_addons set name = 'Extra page', description = 'Add pages beyond the five in the base site.', site_id = 'pages', category = 'content', popular = false, price_usd = 190, monthly_usd = 0, per_unit = true, sort = 12 where code = 'extra_page';
update public.catalogue_addons set name = 'Professional copywriting', description = 'Five pages of copy written to sell and ready for Google. You don''t write a word.', site_id = 'copy', category = 'content', popular = false, price_usd = 790, monthly_usd = 0, per_unit = false, sort = 13 where code = 'copywriting';
update public.catalogue_addons set name = 'Blog / news', description = 'Post offers, events and news yourself, and give Google more to find.', site_id = 'blog', category = 'content', popular = false, price_usd = 490, monthly_usd = 0, per_unit = false, sort = 14 where code = 'blog';
update public.catalogue_addons set name = 'Scroll storytelling & motion', description = 'Cinematic scrolling and animation, like Haras La Alhambra and Rosario Travel.', site_id = 'story', category = 'content', popular = false, price_usd = 1900, monthly_usd = 0, per_unit = false, sort = 15 where code = 'scroll_storytelling';
update public.catalogue_addons set name = 'Brand identity', description = 'Logo, colors, fonts and a short brand guide.', site_id = 'brand', category = 'content', popular = false, price_usd = 1900, monthly_usd = 0, per_unit = false, sort = 16 where code = 'brand_identity';
update public.catalogue_addons set name = 'AI assistant', description = 'Answers questions about your services, prices, availability and hours 24/7 in any language, then hands off to you.', site_id = 'ai', category = 'tech', popular = true, price_usd = 1290, monthly_usd = 69, per_unit = false, sort = 17 where code = 'ai_assistant';
update public.catalogue_addons set name = 'AI WhatsApp bot', description = 'Replies to your WhatsApp chats on the official API. Meta''s message fees apply.', site_id = 'wabot', category = 'tech', popular = false, price_usd = 1900, monthly_usd = 149, per_unit = false, sort = 18 where code = 'ai_whatsapp_bot';
update public.catalogue_addons set name = 'Installable app', description = 'Customers, guests or families add you to their home screen like an app, and you can send them updates.', site_id = 'pwa', category = 'tech', popular = false, price_usd = 690, monthly_usd = 0, per_unit = false, sort = 19 where code = 'installable_app';
update public.catalogue_addons set name = 'Edit-it-yourself panel', description = 'Change prices, menus, listings, photos and hours from your phone, without calling anyone.', site_id = 'cms', category = 'tech', popular = false, price_usd = 790, monthly_usd = 0, per_unit = false, sort = 20 where code = 'edit_panel';
update public.catalogue_addons set name = 'Domain + business email', description = 'Your own domain, SSL and @yourbusiness email. Renews yearly.', site_id = 'domain', category = 'ops', popular = false, price_usd = 190, monthly_usd = 0, per_unit = false, sort = 21 where code = 'domain_email';

-- Care plans
update public.catalogue_care_plans set name = 'Basic Care', description = 'Hosting, backups, security updates and 1 hour of changes a month', monthly_usd = 129 where code = 'basic';
update public.catalogue_care_plans set name = 'Pro Care', description = 'Everything in Basic, plus 3 hours of changes, a monthly report and priority WhatsApp support', monthly_usd = 249 where code = 'pro';
update public.catalogue_care_plans set name = 'Growth Partner', description = '6 hours a month, ongoing improvements and a new promo page every month', monthly_usd = 449 where code = 'growth';

-- Bonuses (free with packages, never sold separately)
insert into public.catalogue_bonuses (code, name, description, value_usd, sort) values
  ('qrkit', 'QR kit', 'Print-ready cards and stickers for counters, rooms, tables or reception that open your site, booking and reviews.', 250, 1),
  ('launch', 'Launch promo pack', '10 ready-to-post graphics and captions that announce your new site, ordering and booking.', 450, 2),
  ('switch', 'Go-direct kit', 'Inserts, emails and a short script that move repeat customers from apps and booking sites to buying from you direct.', 350, 3),
  ('calls', 'Growth calls', 'Three one-hour strategy calls in your first six months, to turn the numbers into more customers.', 600, 4)
on conflict (code) do update set name = excluded.name, description = excluded.description, value_usd = excluded.value_usd, sort = excluded.sort;

-- Packages
update public.catalogue_packages set name = 'Presence', tagline = 'Get found. Get chosen.', best_for = 'New businesses, and anyone whose website is out of date, a PDF or a social media page.', description = 'Get found. Get chosen. Best for: New businesses, and anyone whose website is out of date, a PDF or a social media page.', includes = array['A fast site that looks great on every phone', 'Prices, menus or listings you update yourself', 'Show up on Google Search and Google Maps', 'Enquiries and bookings straight to your phone', 'QR codes that turn happy customers into Google reviews']::text[], price_usd = 2900, weeks_min = 2, weeks_max = 3, included_care_plan = 'basic', included_care_months = 1, ai_usage_months = 0, items = '{"whatsapp_enquiries":1,"local_seo":1,"analytics":1,"edit_panel":1,"review_booster":1}'::jsonb, bonuses = array['qrkit']::text[], payment_plan = '50_50', featured = false, promise = false, case_slug = null, site_id = 'presence' where code = 'presence';
insert into public.catalogue_package_prices (package_code, market_code, price) values ('presence', 'US', 2900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('presence', 'CA', 3900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('presence', 'MX', 24900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('presence', 'UK', 2400) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('presence', 'EU', 2700) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('presence', 'AU', 4400) on conflict (package_code, market_code) do update set price = excluded.price;
update public.catalogue_packages set name = 'Full House', tagline = 'Fully booked. Keep 100% of every sale.', best_for = 'Hotels, restaurants, travel agencies, schools and clinics that take bookings, orders or enrolments.', description = 'Fully booked. Keep 100% of every sale. Best for: Hotels, restaurants, travel agencies, schools and clinics that take bookings, orders or enrolments.', includes = array['Everything in Presence', 'Online bookings, orders or enrolments with card payments', 'Deposits and reminders that stop no-shows', 'Copy written for you, ready for Google', 'A second language and 3 extra pages']::text[], price_usd = 5900, weeks_min = 4, weeks_max = 5, included_care_plan = 'pro', included_care_months = 3, ai_usage_months = 0, items = '{"extra_page":3,"extra_language":1,"edit_panel":1,"whatsapp_enquiries":1,"booking_deposits":1,"online_store":1,"online_payments":1,"local_seo":1,"analytics":1,"review_booster":1,"copywriting":1}'::jsonb, bonuses = array['qrkit', 'launch', 'switch']::text[], payment_plan = '50_50', featured = true, promise = true, case_slug = 'fogo-de-chao', site_id = 'fullhouse' where code = 'full_house';
insert into public.catalogue_package_prices (package_code, market_code, price) values ('full_house', 'US', 5900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('full_house', 'CA', 7900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('full_house', 'MX', 49900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('full_house', 'UK', 4900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('full_house', 'EU', 5400) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('full_house', 'AU', 8900) on conflict (package_code, market_code) do update set price = excluded.price;
update public.catalogue_packages set name = 'Flagship', tagline = 'Become the name everyone talks about.', best_for = 'Hotels, destination venues, schools, groups and brands that want to lead their category.', description = 'Become the name everyone talks about. Best for: Hotels, destination venues, schools, groups and brands that want to lead their category.', includes = array['Everything in Full House', 'A cinematic site that tells your story', 'An AI assistant that answers customers 24/7', 'Gift cards, events and group enquiries', 'A full brand identity, 3 languages and an installable app']::text[], price_usd = 11900, weeks_min = 7, weeks_max = 9, included_care_plan = 'pro', included_care_months = 6, ai_usage_months = 3, items = '{"extra_page":5,"extra_language":2,"edit_panel":1,"online_store":1,"online_payments":1,"whatsapp_enquiries":1,"booking_deposits":1,"scroll_storytelling":1,"ai_assistant":1,"local_seo":1,"analytics":1,"copywriting":1,"brand_identity":1,"installable_app":1,"review_booster":1,"gift_cards":1,"events":1}'::jsonb, bonuses = array['qrkit', 'launch', 'switch', 'calls']::text[], payment_plan = '40_30_30', featured = false, promise = true, case_slug = 'haras-la-alhambra', site_id = 'flagship' where code = 'flagship';
insert into public.catalogue_package_prices (package_code, market_code, price) values ('flagship', 'US', 11900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('flagship', 'CA', 15900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('flagship', 'MX', 99900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('flagship', 'UK', 9900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('flagship', 'EU', 10900) on conflict (package_code, market_code) do update set price = excluded.price;
insert into public.catalogue_package_prices (package_code, market_code, price) values ('flagship', 'AU', 17900) on conflict (package_code, market_code) do update set price = excluded.price;

-- Portfolio: every live project on marvzstudio.com (same order as the site)
insert into public.portfolio_projects (slug, name, sector, kind, tagline, description, languages, tags, live_url, case_study, sort) values
  ('rosario-travel', 'Rosario Travel', 'Travel · Hospitality', 'Website + Booking', 'Journeys through the Andes.', 'A travel agency site for private journeys to the Salar de Uyuni, Lake Titicaca, Machu Picchu, Patagonia and beyond. A scroll-driven film follows the route, journeys are bookable with live departures, “Spin the Andes” hands out promo codes, and Rosario AI plans trips in six languages. The team runs bookings, hotel stays and leads from its own portal.', 'EN · ES · PT · FR · DE · 中文', array['Booking engine', 'AI concierge', '6 languages', 'Team portal', 'Scroll film']::text[], 'https://rosario-travel.vercel.app/', false, 1),
  ('hoteles-rosario', 'Hoteles Rosario', 'Hospitality', 'Website + Booking', 'Four houses on the roof of the Andes.', 'A site for four handcrafted hotels on Lake Titicaca, in Uyuni and in La Paz. Guests check live availability and prices and book online or on WhatsApp, Rosar-IA answers questions as an AI concierge, and staff manage bookings, arrivals and an occupancy calendar from an admin panel.', 'English · Spanish', array['Hotel booking', 'AI concierge', 'Admin panel', 'Bilingual', 'Motion']::text[], 'https://rosario-hotels.vercel.app/', false, 2),
  ('ame-coffee', 'AMÉ Specialty Coffee', 'Food · Café & bar', 'Website', 'Love, laugh and live.', 'A one-page site for a specialty coffee shop and cocktail bar in Santa Cruz. As you scroll, a 3D cappuccino is made in front of you, from falling beans to latte art. Every drink on the bar menu pours with liquid physics, tables are booked through a WhatsApp flow, and Amel-IA answers as the virtual host.', 'Spanish', array['3D scroll story', 'WhatsApp bookings', 'AI host', 'Interactive menu']::text[], 'https://ame-coffee-2.vercel.app/', false, 3),
  ('coded', 'Coded', 'Education · Travel', 'Website', 'The world is the classroom.', 'A bilingual site for a borderless STEAM school that takes 11 to 17-year-olds to Orlando, the UK and Tokyo for hands-on tech programs. Families and schools compare programs and upcoming cohorts, read the safety model and book a call, and Cody, an AI assistant, answers their questions.', 'Spanish · English', array['Programs & cohorts', 'AI assistant', 'Bilingual', 'Lead generation']::text[], 'https://coded-five.vercel.app/es', false, 4),
  ('haciendas-urucu', 'Haciendas Urucú', 'Agribusiness', 'Website', 'Bolivia''s productive zebu.', 'A site for a Nelore, Nelore Mocho and Sindi cattle breeder in eastern Bolivia. It shows the herd, award-winning genetics and field results, lists upcoming auctions and shows, and connects buyers on WhatsApp or with Marvin, an AI assistant that knows every animal on the site.', 'Spanish · English · Portuguese', array['Herd catalog', 'AI assistant', '3 languages', 'WhatsApp concierge']::text[], 'https://haciendas-urucu.vercel.app/es/', false, 5),
  ('ventura-mall', 'Ventura Mall', 'Retail · Shopping center', 'Website', 'Live it big.', 'A one-page site for a shopping mall in Equipetrol Norte, Santa Cruz. About 18,000 WebGL particles spell VENTURA and scatter into a galaxy as you scroll. Below that, visitors browse a searchable store directory, the food court and experiences, and see whether the mall is open right now.', 'Spanish', array['WebGL', 'Store directory', 'Scroll motion', 'Opening hours']::text[], 'https://ventura-mall.vercel.app/', false, 6),
  ('sarumadi', 'Sarumadi', 'Hardware · E-commerce', 'Online store', 'A world of solutions.', 'An online store for a tools and hardware importer in Santa Cruz carrying Truper, Pretul, Volteck and more. Shoppers search 500 products by department and brand, send their cart as an order on WhatsApp or book a showroom visit, and an AI assistant finds the right product from a plain description of the job.', 'Spanish', array['E-commerce', '500 products', 'AI shopping assistant', 'WhatsApp orders']::text[], 'https://sarumadi-srl.vercel.app/', false, 7),
  ('bencar', 'Bencar', 'Tech retail · E-commerce', 'Online store', 'Apple products and more.', 'A premium online store for an Apple and Anker reseller. A 3D logo opens the site, then the iPhone plays as you scroll. Product pages turn through every angle and colour, the bag sends the order to WhatsApp with totals in dollars and bolivianos, and Kleber, an AI receptionist, answers from the catalog.', 'Spanish', array['E-commerce', '3D & scroll motion', 'AI receptionist', 'WhatsApp checkout']::text[], 'https://bencar-store.vercel.app/', false, 8),
  ('isotek', 'ISOTEK LATAM', 'Industrial engineering', 'Website', 'One supplier. Turnkey EPC projects.', 'A bilingual site for an industrial engineering, procurement and construction company working across Latin America: motor control centers, low and medium voltage, instrumentation and metal fabrication. The whole site is drawn like a single-line electrical diagram, and the team updates projects and news from its own content studio.', 'Spanish · English', array['B2B', 'Project portfolio', 'CMS', 'Bilingual', 'Art direction']::text[], 'https://isotek-amber.vercel.app/es', false, 9),
  ('haras-la-alhambra', 'Haras La Alhambra', 'Equestrian', 'Website', 'Raised with patience. Selected with rigor.', 'A cinematic, bilingual site for a breeder of Purebred Arabian and Pura Raza Española horses in Santa Cruz, founded in 1993. The film plays through the cut-out letters of ALHAMBRA, then the site moves through bloodlines, the estate, evening events, the riding school and services, with “Spirit”, an AI assistant that answers visitors'' questions.', 'Spanish · English', array['Art direction', 'Scroll storytelling', 'AI assistant', 'Bilingual', 'Motion']::text[], 'https://haras-la-alhambra.vercel.app/', true, 10),
  ('fuerzaflow', 'FuerzaFlow', 'Fitness · AI', 'Web app · PWA', 'Strength that flows with you.', 'An AI strength coach that builds your training program around your days and equipment, adjusts every workout to how you feel, and tracks macros from a photo. It installs from the browser, works offline and runs in six languages.', 'EN · ES · PT · FR · DE · IT', array['Product design', 'PWA', 'AI coach', '6 languages', 'Themes']::text[], 'https://fuerzaflow.vercel.app/', false, 11),
  ('restobar-os', 'RestoBar OS', 'Restaurants · SaaS', 'SaaS', 'Your restaurant, under control. From your phone.', 'A restaurant operating system for bars and restaurants in Bolivia. Waiters take orders on their own phones, each ticket goes to its kitchen station with a timer, staff get role-based permissions, invoicing is built in, and the day''s close is sent to the owner on WhatsApp.', 'Spanish', array['SaaS', 'POS', 'Kitchen display', 'Roles & permissions', 'WhatsApp']::text[], 'https://restobar-os.vercel.app/', true, 12),
  ('fogo-de-chao', 'Fogo de Chão Ventura Sur', 'Hospitality', 'Website', 'From the fire to your table.', 'A warm, editorial site for a gaúcho churrascaria in Mall Ventura Sur, Santa Cruz: menu, cuts, the Market Table, weekly specials and events, with WhatsApp reservations, in six languages.', 'ES · EN · PT · FR · DE · ZH', array['Restaurant', 'Reservations', '6 languages', 'CMS', 'Art direction']::text[], 'https://fogo-de-chao-ventura-sur.vercel.app/es', true, 13),
  ('don-corte-fino', 'Don Corte Fino', 'Food · E-commerce', 'Website + Shop', 'It''s not just beef… it''s Wangus.', 'Brand site and online shop for Wangus beef (Wagyu × Angus), finished in a Santa Cruz feedlot and cut by hand. It includes an interactive cut guide, signature boxes, and WhatsApp ordering with delivery across Santa Cruz de la Sierra.', 'Spanish · English', array['E-commerce', 'Brand storytelling', 'Cut guide', 'WhatsApp ordering']::text[], 'https://new-don-corte-fino.vercel.app/en', false, 14),
  ('helibol', 'Helibol', 'Aviation', 'Website', 'Where the roads end, we begin.', 'A site for a family-run helicopter operator flying in Bolivia since 1988: energy and mining, rescue and MEDEVAC, firefighting, cargo, VIP and scenic flights. It presents the fleet and safety culture and gives a 24/7 emergency line.', 'Spanish · English', array['Corporate', 'Fleet showcase', 'Bilingual', 'Lead generation']::text[], 'https://helibol.vercel.app/es', false, 15),
  ('spc', 'SPC Impresores', 'Manufacturing', 'Website', 'Printing the best of Bolivia.', 'A site for a leader in Bolivia''s printing industry since 2001: food and pharmaceutical packaging, commercial printing, books, magazines and on-demand digital print. It has a services catalog, a step-by-step process and WhatsApp quotes with an on-site assistant.', 'Spanish · English', array['B2B', 'Industrial', 'Quoting flow', 'AI assistant']::text[], 'https://spc-3-0.vercel.app/', false, 16),
  ('firuwalk', 'FiruWalk', 'Pets · Marketplace', 'Web app', 'Happy walks, calm owners.', 'A family dog-walking service in Santa Cruz. Owners book recurring walks with verified walkers, follow each walk on live GPS, get photo reports when it ends and pay by QR. Walkers get their own sign-up and dashboard.', 'Spanish · English', array['Marketplace', 'Booking', 'Live GPS', 'QR payments']::text[], 'https://firu-walk.vercel.app/', false, 17),
  ('bloom', 'Bloom', 'Wellness', 'App', 'Small habits. Big change.', 'A friendly habit tracker. You build routines in a few minutes a day, and a little companion grows every time you show up. It''s built as a cross-platform app with Expo and React Native and runs in the browser.', 'English', array['Mobile app', 'React Native', 'Gamification', 'Character design']::text[], 'https://bloom-habits-two.vercel.app/', false, 18),
  ('sccs-website', 'Santa Cruz Cooperative School', 'Education', 'Website', 'Two diplomas. One unrivaled future.', 'The main website for a PK–12 American international school in Bolivia, home of the Jaguars. It covers admissions, the dual U.S. and Bolivian diploma, campus and facilities, safety and student life, with site-wide search and a full navigation system.', 'English · Spanish', array['Education', 'Information architecture', 'Search', 'Admissions']::text[], 'https://sccs-website-eight.vercel.app/', false, 19),
  ('sccs-sis', 'SCCS SIS', 'Education · SaaS', 'Web app · PWA', 'Every student. One place.', 'A student information system that holds records, grades, Google Classroom and family communication for both the U.S. diploma and the Bolivian Bachillerato. It works in English and Spanish, installs on any phone, and search returns in under 72 ms.', 'English · Spanish', array['SIS', 'Gradebook', 'Google Classroom', 'PWA', 'Role-based']::text[], 'https://sccs-sis.vercel.app/?source=pwa', false, 20),
  ('sccs-student-os', 'SCCS Student OS', 'Education · SaaS', 'Web app', 'Every student, seen clearly.', 'One calm, bilingual workspace for school staff covering discipline, learning support and positive behavior. Accommodations travel with the student, and a referral can go from the morning dashboard to a compliant record in under a minute.', 'English · Spanish', array['Dashboard', 'Learning support', 'Behavior', 'Bilingual']::text[], 'https://sccs-student-os.vercel.app/welcome', false, 21),
  ('sccs-store', 'SCCS Store', 'Education · E-commerce', 'E-commerce', 'Back to school, Jaguars.', 'The official school store for uniforms, sportswear, backpacks and keepsakes. Families shop by grade level, buy discounted kits, and pick up their orders at school.', 'Spanish · English', array['E-commerce', 'Catalog', 'Kits', 'Pickup']::text[], 'https://sccs-store-app.vercel.app/', false, 22),
  ('acs-calvert', 'ACS Calvert', 'Education', 'Website', 'Bolivia''s American school since 1955.', 'A website for a U.S.-accredited, English-language school in La Paz that teaches from KG3 to Grade 12 and awards both U.S. and Bolivian diplomas. It covers admissions, learning, student life and community, with quick links to the school''s own tools.', 'English · Spanish', array['Education', 'Admissions', 'Bilingual', 'Editorial']::text[], 'https://acs-calvert.vercel.app/en', false, 23),
  ('fabrizio-saunero', 'Fabrizio Saunero · No. 19', 'Personal brand', 'Portfolio', 'Built by experience. Driven by purpose.', 'A cinematic college-application portfolio told in four chapters: athletics, service, work and independence. It uses match footage, animated stats, a division-climb ladder, horizontal galleries and scroll-driven storytelling.', 'English', array['Storytelling', 'Video', 'GSAP motion', 'College application']::text[], 'https://fabrizio-saunero-2.vercel.app/', false, 24),
  ('fabrizios', 'Fabrizio Saunero', 'Personal brand', 'Portfolio', 'A life built on chances taken.', 'A second, editorial edition of a student-athlete''s portfolio, built around highlights and a gallery: from Bolivia''s 4th Division to Primera A, state titles, varsity captaincy and fundraising for Operation Smile.', 'English', array['Portfolio', 'Editorial', 'Gallery', 'College application']::text[], 'https://fabrizios.vercel.app/', false, 25),
  ('iker-torrico', 'Iker Torrico', 'Personal brand', 'Portfolio', 'Athlete. Performer. Builder.', 'A college portfolio for a competitive athlete, stage performer and young entrepreneur from La Paz: three sports, community projects, commercial sales work, and music with a live band.', 'English', array['Portfolio', 'Personal brand', 'Media library', 'College application']::text[], 'https://ikertorrico-portfolio.vercel.app/', false, 26),
  ('robin-thicke', 'Robin Thicke', 'Music', 'Artist website', 'Five-time GRAMMY nominee. Diamond-selling artist.', 'The official site for a singer, songwriter and producer: the new single with DreamDoll front and center, streaming links, the full story from writing for Michael Jackson and Usher at sixteen to Blurred Lines, plus TV work and 2026 tour dates.', 'English', array['Music', 'Release campaign', 'Tour dates', 'Art direction']::text[], 'https://robin-thicke.vercel.app/', false, 27),
  ('farruko', 'Farruko', 'Music', 'Artist website', 'El Talento del Bloque.', 'A high-energy world for the Puerto Rican star''s Cvrbon Vrmor era: the latest remix and singles up top, the EDM remixes with Steve Aoki and Alan Walker, and 15 years of records, videos and story to dig through.', 'Spanish · English', array['Music', 'Discography', 'Video', 'Motion']::text[], 'https://farruko.vercel.app/', false, 28),
  ('jerry-rivera', 'Jerry Rivera', 'Music', 'Artist website', 'El Bebé de la Salsa.', 'The official site for the salsa icon from Humacao: the new album Mi Isla del Encanto, music and videos, a discography that includes the best-selling salsa album in history, Billboard number ones and upcoming shows.', 'Spanish', array['Music', 'Album launch', 'Discography', 'Shows']::text[], 'https://jerry-rivera-oficial.vercel.app/', false, 29),
  ('angello-miami', 'Angello Miami', 'Photography & film', 'Portfolio', 'Be the star of your own timeless masterpiece.', 'A cinematic portfolio for a Miami Beach photographer, filmmaker and creative director with 15+ album covers and 50+ music videos. Artists, brands and couples see the work, the services from portraits to drone, and book a shoot.', 'English', array['Portfolio', 'Photography', 'Booking', 'Art direction']::text[], 'https://angello-miami.vercel.app/', false, 30),
  ('cosmet', 'Cosmet', 'Luxury beauty', 'E-commerce', 'The club that doesn''t require a membership.', 'A luxury beauty store for a retailer selling in Bolivia since 1975: fragrance, makeup and skincare from Chanel, Dior, Guerlain and 60+ houses, new arrivals, gift sets and in-store appointments across Santa Cruz, La Paz and Cochabamba.', 'Spanish', array['E-commerce', 'Luxury', 'Catalog', 'Appointments']::text[], 'https://cosmet-sable.vercel.app/', false, 31),
  ('extracto-importado', 'Extracto Importado', 'Fragrance', 'E-commerce', 'Your scent speaks for you.', 'A store built to sell during Black Friday: 156 high-concentration fragrances that last 8+ hours, 100 ml bottles at Bs 350, bundles of two and four, free shipping to all nine departments and a virtual assistant to pick the right scent.', 'Spanish', array['E-commerce', 'Promotions', 'Bundles', 'WhatsApp']::text[], 'https://extracto-importado-beryl.vercel.app/', false, 32),
  ('prompt-atlas', 'Prompt Atlas', 'AI tools', 'Web app', 'Type this. Get this.', 'An AI prompt library for images and video: 599 prompts and 1,799 copy-ready examples for Google Flow, Veo, ChatGPT, Midjourney and Higgsfield, each with real rendered results, plus prompt builders and step-by-step campaign workflows.', 'English', array['Web app', 'AI', 'Search', 'Library']::text[], 'https://prompt-library-seven-theta.vercel.app/', false, 33),
  ('product-suite', 'Product Suite', 'Creator tools · SaaS', 'Web app', 'Make it. Find buyers. Send. Launch.', 'A guided app that takes a beginner from idea to launched digital product in four steps: make the ebook, find creators and shops to sell to, email them safely, and prepare the store page and launch posts. It starts in a free demo mode.', 'English', array['Web app', 'Guided workflow', 'Outreach', 'Demo mode']::text[], 'https://product-suite-roan.vercel.app/', false, 34),
  ('hattori', 'Hattori', 'Food · Nikkei restaurant', 'Website', 'Cocina con Sentimiento.', 'A dark, editorial site for a Nikkei fusion restaurant with two locations in Santa Cruz. The menu is laid out like a card deck of rolls, ceviches and causas with real photos and prices, and HattorIA, an ordering assistant, takes orders straight to WhatsApp.', 'Spanish', array['Restaurant', 'Menu', 'AI ordering', 'WhatsApp', 'Art direction']::text[], 'https://hattori-rose.vercel.app/', false, 35),
  ('chickens-kingdom', 'Chicken''s Kingdom', 'Food · Fast food chain', 'Website + ordering', 'Con la pechuga en alto.', 'An ordering site for a fried-chicken chain with 14 branches in Cochabamba and Santa Cruz since 2000. Combos and weekly promos up front, a live “open now” count, branch picker for delivery or pickup, checkout in the cart and Pollit-IA, an assistant that builds the order for WhatsApp.', 'Spanish', array['Restaurant chain', 'Online ordering', 'AI assistant', 'Promotions', 'WhatsApp']::text[], 'https://chickens-kingdom.vercel.app/', false, 36),
  ('pollos-campeon', 'Pollos Campeón', 'Food · Fast food chain', 'Website + ordering', 'El pollo #1 de Bolivia.', 'A rebuild for a rotisserie-chicken chain founded in 1981 with 16 branches in Santa Cruz. A combo for every weekday, a reservable Christmas pack, the full menu, branch finder and Campe-IA, an ordering assistant backed by a real order database.', 'Spanish', array['Restaurant chain', 'Online ordering', 'AI assistant', 'Backend', 'WhatsApp']::text[], 'https://pollos-campeon.vercel.app/', false, 37),
  ('ugos-pizza', 'Ugo''s Pizza', 'Food · Pizzeria chain', 'Website + ordering', 'Sólo para hermosos.', 'A loud, playful site for a sourdough pizza chain with 9 branches in Santa Cruz. Monthly promos, family combos from Bs 60, La Scoobyneta delivery, the full menu and Ugo-IA, an assistant that takes the order to the nearest branch on WhatsApp.', 'Spanish', array['Restaurant chain', 'Online ordering', 'AI assistant', 'Promotions', 'WhatsApp']::text[], 'https://ugos-pizza-2.vercel.app/', false, 38),
  ('pizza-rio', 'Pizza Río', 'Food · Pizzeria chain', 'Website + ordering', '#ConVosEnTodas.', 'An ordering site for a 21-branch pizza chain in Santa Cruz. Daily promos in a hero carousel, combos, reels, a branch picker for delivery or pickup, Rio-IA for ordering, and a private admin with reports.', 'Spanish', array['Restaurant chain', 'Online ordering', 'AI assistant', 'Admin & reports', 'WhatsApp']::text[], 'https://pizza-rio-orpin.vercel.app/', false, 39),
  ('zapi-piza', 'Zapi Piza', 'Food · Pizzeria chain', 'Website + back office', 'Hecha para compartir.', 'A site and back office for a 9-branch pizzeria in Santa Cruz. Customers see the monthly “Yapa”, anniversary combos and the full menu and order through Zapi-IA; staff get a live orders board, manual orders, a customer CRM and an 86 list for sold-out items.', 'Spanish', array['Restaurant chain', 'Back office', 'Live orders', 'CRM', 'AI assistant']::text[], 'https://zapi-piza.vercel.app/', false, 40),
  ('wistupiku', 'Wistʼupiku', 'Food · Bakery chain', 'Website + ordering', 'El sabor de la tradición desde 1939.', 'A warm, heritage site for a Bolivian empanada and pastry house with 29 stores in Cochabamba, Santa Cruz, La Paz and Sucre. Live store status, the Combo Tradición, the full menu and Caser-IA, an assistant that sends the order to your store on WhatsApp.', 'Spanish', array['Heritage brand', 'Online ordering', 'AI assistant', 'Multi-city', 'WhatsApp']::text[], 'https://wistupiku.vercel.app/', false, 41),
  ('iri-cookies', 'IriCookies', 'Food · Bakery', 'Online shop', 'Cookies with good fillings.', 'A pink-and-black shop for a Santa Cruz cookie bakery. Visitors build a box of 6 or 12 from the flavour list, pick the day and time for pickup or delivery, and the order is confirmed on WhatsApp. Every cookie is hand-baked on the chosen day.', 'Spanish · English', array['E-commerce', 'Build-a-box', 'Scheduling', 'WhatsApp', 'Brand']::text[], 'https://iri-cookies.vercel.app/', false, 42),
  ('patio-design', 'Patio Design', 'Retail · Lifestyle center', 'Website', 'Un lugar de estar.', 'A site for a Santa Cruz lifestyle center where fashion and food meet among plants and fountains. A store and restaurant directory, events and seasonal campaigns like Black Week, opening hours and directions, with a calm editorial look.', 'Spanish', array['Shopping center', 'Directory', 'Events', 'Editorial design']::text[], 'https://patio-design-three.vercel.app/', false, 43),
  ('bolivia-fitness', 'Bolivia Fitness', 'Fitness · E-commerce', 'E-commerce', 'Suplementos americanos originales.', 'An online store for an official Dragon Pharma and ProSupps distributor in 7 Bolivian cities. Full catalog by category, a Black Friday campaign with a countdown, branch finder, nationwide shipping and LeonIA, a free AI coach that builds a training plan and recommends supplements.', 'Spanish · English', array['E-commerce', 'AI coach', 'Campaigns', 'CRM', 'Dark mode']::text[], 'https://bolivia-fitness.vercel.app/', false, 44),
  ('macororo', 'Macororó 16 | 17', 'Real estate', 'Website', 'El ícono de las alturas.', 'A launch site for two 37-floor towers joined by a structural bridge in Santa Cruz. A 3D scroll sequence on the homepage, then a live explorer of floors, availability, interiors, views and amenities, all on real photography.', 'Spanish', array['Real estate', '3D scroll', 'Unit explorer', 'Motion']::text[], 'https://macororo-16-17.vercel.app/', false, 45),
  ('founders-ai', 'Founders AI', 'Startups · AI · SaaS', 'SaaS', 'See the next generation of founders before anyone else.', 'The intelligence engine of a startup ecosystem in Santa Cruz: live data on companies, founders, investors and deals across Latin America, with search, signals and an API. The marketing site, docs and status page sit alongside an invite-only app.', 'English · Spanish', array['SaaS', 'Data platform', 'Search', 'API', 'Dashboard']::text[], 'https://founders-ai-bice.vercel.app/', false, 46),
  ('volt-lab', 'Volt Lab', 'Education · STEM for kids', 'Web app', 'Build real gadgets with Arduino.', 'A game that teaches kids Arduino. They snap code blocks together, wire LEDs, buttons and motors on a 3D breadboard, and work through 18 missions across 6 worlds for stars, XP and robot parts. Teachers create classes, set homework with due dates and watch progress.', 'English', array['EdTech', 'Game design', '3D', 'Classrooms', 'Block coding']::text[], 'https://volt-lab-five.vercel.app/', false, 47),
  ('ai-creators-guild', 'AI Creators Guild', 'Education · AI course', 'Web app', 'Learn AI by making things.', 'A student hub for a 70-lesson AI course. Quests cover images, video, websites, agents, mobile apps and games and end in a Demo Day, with a Guild card, XP and streaks, tool guides and a help ladder for when students get stuck.', 'English', array['EdTech', 'Gamification', 'Course platform', 'AI']::text[], 'https://ai-creators-guild.vercel.app/', false, 48),
  ('ap-precalc', 'Precalc Playbook', 'Education · AP study guide', 'Web app', 'lim study→∞ score = A.', 'An interactive AP Precalculus guide for Units 1 and 2. Every College Board topic is split into short levels with a quick check, then an MCQ Arena and FRQ Gym in exam style, a 7-day plan, topic-matched video lessons and an AI tutor. Progress saves on the device.', 'English', array['EdTech', 'Study guide', 'Practice exams', 'AI tutor']::text[], 'https://ap-precalc-playbook.vercel.app/', false, 49),
  ('apush', 'US AP History', 'Education · AP study guide', 'Web app', 'Let''s make history stick.', 'An AP U.S. History study hub for Units 1 to 5 (1491–1877), told with real paintings, history''s “group chats”, flashcards, timeline games and AP-style questions, with Mr Marvin, an AI tutor, on every page.', 'English', array['EdTech', 'Storytelling', 'Flashcards', 'AI tutor']::text[], 'https://apush-field-notes.vercel.app/', false, 50)
on conflict (slug) do update set name = excluded.name, sector = excluded.sector, kind = excluded.kind, tagline = excluded.tagline, description = excluded.description,
  languages = excluded.languages, tags = excluded.tags, live_url = excluded.live_url, case_study = excluded.case_study, sort = excluded.sort, active = true;

-- Base site (no package): US$ 1,900, up to 5 pages, built for phones, fast.
update public.catalogue_packages
   set tagline = 'Up to 5 pages, built for phones, fast.', best_for = 'A starting point to build your own with add-ons.',
       description = 'Base site: up to 5 pages, built for phones, fast. No care plan included (changes billed hourly).',
       price_usd = 1900, site_id = 'base'
 where code = 'base';
insert into public.catalogue_package_prices (package_code, market_code, price)
select 'base', m.code, public.nice_price(1900 * m.factor) from public.markets m
 where m.code <> 'US' and m.pricing_enabled and m.factor is not null
on conflict (package_code, market_code) do update set price = excluded.price;

insert into public.catalogue_terms (key, value, description) values
  ('base_site',      '{"usd":1900,"pages":5}',                       'Base site price and pages (no package)'),
  ('card_fee',       '{"percent":3}',                                'Card-processing share used in the commission calculator'),
  ('pricing_source', '"https://marvzstudio.com/#pricing"',           'Public price list the catalogue mirrors'),
  ('portfolio_url',  '"https://marvzstudio.com"',                    'Public portfolio'),
  ('guarantees', '["Love-It Guarantee: approve the homepage design first; if not loved after two rounds, a fresh design free",
                   "On-Time Guarantee: a month of care free for every week late (for reasons on our side)",
                   "Full-House Promise (Full House, Flagship): if after 90 days the site is not bringing more direct bookings, orders or enquiries, work continues free for up to 90 more days",
                   "Yours, forever: no lock-in, no cut of sales; site, domain, code and customer list belong to the client"]',
   'Guarantees published on marvzstudio.com')
on conflict (key) do update set value = excluded.value, description = excluded.description;

-- ---------------------------------------------------------------------------
-- quote_deal: same signature, now quotes exactly like the site's quote builder
-- ---------------------------------------------------------------------------
create or replace function public.quote_deal(
  p_package      text,
  p_addons       jsonb default '[]',
  p_market       text default 'US',
  p_payment_plan payment_plan default '50_50',
  p_rush         boolean default false,
  p_care_plan    text default null
) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  m public.markets;
  pk record; ad record; cp record; a record; it record; bn record;
  v_lines jsonb := '[]';
  v_sub numeric := 0; v_sub_usd numeric := 0;
  v_mon numeric := 0; v_mon_usd numeric := 0;
  v_rush_pct numeric := coalesce((public._term('rush')->>'percent')::numeric, 25);
  v_rush numeric := 0; v_rush_usd numeric := 0;
  v_total numeric; v_total_usd numeric;
  v_unit numeric; v_mon_unit numeric; v_qty int; v_incl int;
  v_sched jsonb := '[]'; v_split numeric[]; v_labels text[]; v_acc numeric := 0; v_amt numeric; i int;
  v_included jsonb := '[]'; v_skipped jsonb := '[]';
  v_weeks jsonb; v_care text; v_start_month int;
  v_value numeric; v_bonus_value numeric := 0;
  v_base_usd numeric := coalesce((public._term('base_site')->>'usd')::numeric, 1900);
  v_has_pk boolean := false; v_items jsonb := '{}'; v_pk_name text; v_pk_local numeric; v_case text;
  v_pk_care text; v_pk_care_months int := 0;
begin
  if not public.is_member() then raise exception 'Not a registered Squad CRM agent' using errcode = '42501'; end if;

  select * into m from public.markets where code = upper(coalesce(p_market, 'US'));
  if m.code is null then raise exception 'Unknown market % (use US, CA, MX, UK, EU, AU)', p_market; end if;
  perform public.market_price(1, m.code);   -- refuses markets without a price list

  if p_package is not null then
    select p.*, coalesce(pp.price, public.market_price(p.price_usd, m.code)) as local_price
      into pk
      from public.catalogue_packages p
      left join public.catalogue_package_prices pp on pp.package_code = p.code and pp.market_code = m.code
     where p.code = p_package and p.active;
    if pk.code is null then raise exception 'Unknown package "%": quote only from the catalogue', p_package; end if;
    v_has_pk := true; v_items := pk.items; v_pk_name := pk.name; v_pk_local := pk.local_price; v_case := pk.case_slug;
    v_pk_care := pk.included_care_plan; v_pk_care_months := pk.included_care_months;
    v_lines := v_lines || jsonb_build_object('kind', 'package', 'code', pk.code, 'name', pk.name, 'qty', 1,
      'unit_price', pk.local_price, 'monthly_price', 0, 'line_total', pk.local_price, 'unit_price_usd', pk.price_usd);
    v_sub := v_sub + pk.local_price; v_sub_usd := v_sub_usd + pk.price_usd;
    v_weeks := jsonb_build_array(pk.weeks_min, pk.weeks_max);
    v_value := public.market_price(v_base_usd, m.code);

    for it in select ca.*, x.value::int as q from jsonb_each_text(pk.items) x
                join public.catalogue_addons ca on ca.code = x.key order by ca.sort loop
      v_included := v_included || jsonb_build_object('item', case when it.q > 1 then it.q || '× ' else '' end || it.name);
      v_value := v_value + public.market_price(it.price_usd, m.code) * it.q;
      if it.monthly_usd > 0 then   -- e.g. AI assistant usage: billed after the included months
        v_mon := v_mon + public.market_price(it.monthly_usd, m.code, true);
        v_mon_usd := v_mon_usd + it.monthly_usd;
      end if;
    end loop;
    if pk.included_care_months > 0 then
      select * into cp from public.catalogue_care_plans where code = pk.included_care_plan;
      v_included := v_included || jsonb_build_object('item', format('%s %s of %s included', pk.included_care_months,
                      case when pk.included_care_months = 1 then 'month' else 'months' end, cp.name));
      v_value := v_value + public.market_price(cp.monthly_usd, m.code, true) * pk.included_care_months;
    end if;
    if pk.ai_usage_months > 0 then
      v_included := v_included || jsonb_build_object('item', format('%s months of AI usage included', pk.ai_usage_months));
      v_value := v_value + public.market_price((select monthly_usd from public.catalogue_addons where code = 'ai_assistant'), m.code, true) * pk.ai_usage_months;
    end if;
    for bn in select b.* from unnest(pk.bonuses) with ordinality u(code, n)
                join public.catalogue_bonuses b on b.code = u.code order by u.n loop
      v_included := v_included || jsonb_build_object('item', 'Bonus: ' || bn.name);
      v_bonus_value := v_bonus_value + public.market_price(bn.value_usd, m.code);
    end loop;
    v_start_month := greatest(pk.included_care_months, pk.ai_usage_months) + 1;
  end if;

  for a in select * from jsonb_to_recordset(coalesce(p_addons, '[]')) as x(code text, qty int) loop
    select * into ad from public.catalogue_addons where code = a.code and active;
    if ad.code is null then raise exception 'Unknown add-on "%": quote only from the catalogue', a.code; end if;
    v_incl := coalesce((v_items->>ad.code)::int, 0);
    if v_incl > 0 and not ad.per_unit then
      v_skipped := v_skipped || jsonb_build_object('code', ad.code, 'reason', format('already included in %s', v_pk_name));
      continue;
    end if;
    v_qty := case when ad.per_unit then greatest(coalesce(a.qty, 1), 1) else 1 end;   -- per-unit: extra on top of the package
    v_unit := public.market_price(ad.price_usd, m.code);
    v_mon_unit := public.market_price(ad.monthly_usd, m.code, true);
    v_lines := v_lines || jsonb_build_object('kind', 'addon', 'code', ad.code, 'name', ad.name, 'qty', v_qty,
      'unit_price', v_unit, 'monthly_price', v_mon_unit * v_qty, 'line_total', v_unit * v_qty,
      'unit_price_usd', ad.price_usd);
    v_sub := v_sub + v_unit * v_qty;      v_sub_usd := v_sub_usd + ad.price_usd * v_qty;
    v_mon := v_mon + v_mon_unit * v_qty;  v_mon_usd := v_mon_usd + ad.monthly_usd * v_qty;
  end loop;

  -- With a package and no plan picked, the package's plan applies (as on the site).
  v_care := coalesce(p_care_plan, case when v_pk_care_months > 0 then v_pk_care end);
  if v_care is not null then
    select * into cp from public.catalogue_care_plans where code = v_care;
    if cp.code is null then raise exception 'Unknown care plan "%"', v_care; end if;
    v_unit := public.market_price(cp.monthly_usd, m.code, true);
    v_lines := v_lines || jsonb_build_object('kind', 'care_plan', 'code', cp.code, 'name', cp.name, 'qty', 1,
      'unit_price', 0, 'monthly_price', v_unit, 'line_total', 0, 'unit_price_usd', 0);
    v_mon := v_mon + v_unit; v_mon_usd := v_mon_usd + cp.monthly_usd;
  end if;

  if jsonb_array_length(v_lines) = 0 then raise exception 'Nothing to quote: pick a package and/or add-ons'; end if;

  if p_rush then
    v_rush := round(v_sub * v_rush_pct / 100);
    v_rush_usd := round(v_sub_usd * v_rush_pct / 100);
  end if;
  v_total := v_sub + v_rush; v_total_usd := v_sub_usd + v_rush_usd;

  if p_payment_plan = '40_30_30' then
    v_split := array[40, 30, 30]; v_labels := array['Kickoff deposit', 'Design approval', 'Launch'];
  else
    v_split := array[50, 50];     v_labels := array['Kickoff deposit', 'Launch'];
  end if;
  for i in 1 .. cardinality(v_split) loop
    v_amt := case when i = cardinality(v_split) then v_total - v_acc else round(v_total * v_split[i] / 100, 2) end;
    v_acc := v_acc + v_amt;
    v_sched := v_sched || jsonb_build_object('label', v_labels[i], 'percent', v_split[i], 'amount', v_amt);
  end loop;

  return jsonb_build_object(
    'market', m.code, 'currency', m.currency, 'symbol', m.symbol,
    'lines', v_lines,
    'one_off_subtotal', v_sub, 'rush', p_rush, 'rush_percent', v_rush_pct, 'rush_fee', v_rush,
    'one_off_total', v_total, 'monthly_total', v_mon,
    'monthly_starts_month', v_start_month,
    'one_off_total_usd', v_total_usd, 'monthly_total_usd', v_mon_usd,
    'payment_plan', p_payment_plan, 'payment_schedule', v_sched,
    'included', v_included,
    'not_charged', v_skipped,
    'value_if_bought_separately', case when v_has_pk and v_items <> '{}' then v_value end,
    'savings_percent', case when v_has_pk and v_items <> '{}' and v_value > 0 then round((1 - v_pk_local / v_value) * 100) end,
    'bonus_value', case when v_bonus_value > 0 then v_bonus_value end,
    'case_study_url', case when v_case is not null then 'https://marvzstudio.com/work/' || v_case || '/' end,
    'timeline_weeks', v_weeks,
    'pricing_source', 'https://marvzstudio.com/#pricing',
    'notes', 'Prices exclude tax and payment-processor fees.');
end $$;

-- Care subscriptions bill monthly prices with monthly rounding; names now carry "Care".
create or replace function public.start_care_plan(
  p_project_id uuid, p_plan_code text, p_included_months int default null, p_notes text default null
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('dana'); pr record; cp record; m record; dl record; v_id uuid;
  v_included int; v_start date := current_date; v_price numeric;
begin
  select * into pr from public.projects where id = p_project_id;
  if pr is null then raise exception 'Project % not found', p_project_id; end if;
  select * into cp from public.catalogue_care_plans where code = p_plan_code;
  if cp is null then raise exception 'Unknown care plan %', p_plan_code; end if;
  select * into dl from public.deals where id = pr.deal_id;
  select * into m from public.markets where code = coalesce(dl.market_code, 'US');
  select coalesce(p_included_months, pk.included_care_months, 0) into v_included
    from (select 1) x left join public.catalogue_packages pk on pk.code = dl.package_code;
  v_price := public.market_price(cp.monthly_usd, m.code, true);

  insert into public.care_subscriptions (company_id, project_id, plan_code, market_code, currency, monthly_price,
                                         monthly_usd, hours_included, included_until, start_date, renewal_date,
                                         status, notes, created_by)
  values (pr.company_id, p_project_id, cp.code, m.code, m.currency, v_price,
          cp.monthly_usd, cp.hours_included,
          case when v_included > 0 then (v_start + make_interval(months => v_included))::date end,
          v_start, (v_start + interval '1 month')::date, 'active', p_notes, me)
  returning id into v_id;

  perform public._move_stage(pr.lead_id, 'care_plan', format('%s started', cp.name));
  perform public.log_activity('start_care_plan', 'care_subscription', v_id, pr.lead_id,
    format('%s started for %s (%s %s/mo%s)', cp.name, pr.name, m.currency, to_char(v_price, 'FM999,990'),
           case when v_included > 0 then format(', first %s month(s) included', v_included) else '' end), '{}');
  return jsonb_build_object('status', 'active', 'subscription_id', v_id);
end $$;

-- ---------------------------------------------------------------------------
-- Read RPCs for the Grok bots
-- ---------------------------------------------------------------------------
-- The whole price list in one market's currency, exactly as marvzstudio.com shows it.
create or replace function public.get_price_list(p_market text default 'US') returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m public.markets;
begin
  if not public.is_member() then raise exception 'Not a registered Squad CRM agent' using errcode = '42501'; end if;
  select * into m from public.markets where code = upper(coalesce(p_market, 'US'));
  if m.code is null then raise exception 'Unknown market %', p_market; end if;
  perform public.market_price(1, m.code);
  return jsonb_build_object(
    'market', m.code, 'currency', m.currency, 'symbol', m.symbol,
    'source', 'https://marvzstudio.com/#pricing',
    'packages', (select coalesce(jsonb_agg(jsonb_build_object(
        'code', p.code, 'name', p.name, 'tagline', p.tagline, 'best_for', p.best_for,
        'price', coalesce(pp.price, public.market_price(p.price_usd, m.code)), 'price_usd', p.price_usd,
        'weeks', jsonb_build_array(p.weeks_min, p.weeks_max), 'highlights', to_jsonb(p.includes),
        'included_addons', p.items, 'included_care_plan', p.included_care_plan, 'included_care_months', p.included_care_months,
        'ai_usage_months', p.ai_usage_months, 'bonuses', to_jsonb(p.bonuses), 'payment_plan', p.payment_plan,
        'featured', p.featured, 'full_house_promise', p.promise,
        'case_study_url', case when p.case_slug is not null then 'https://marvzstudio.com/work/' || p.case_slug || '/' end)
        order by p.sort), '[]')
      from public.catalogue_packages p
      left join public.catalogue_package_prices pp on pp.package_code = p.code and pp.market_code = m.code
     where p.active),
    'addons', (select coalesce(jsonb_agg(jsonb_build_object(
        'code', a.code, 'name', a.name, 'description', a.description, 'category', a.category, 'popular', a.popular,
        'price', public.market_price(a.price_usd, m.code), 'monthly', public.market_price(a.monthly_usd, m.code, true),
        'per_unit', a.per_unit) order by a.sort), '[]')
      from public.catalogue_addons a where a.active),
    'care_plans', (select coalesce(jsonb_agg(jsonb_build_object(
        'code', c.code, 'name', c.name, 'description', c.description, 'hours_included', c.hours_included,
        'monthly', public.market_price(c.monthly_usd, m.code, true)) order by c.sort), '[]')
      from public.catalogue_care_plans c),
    'bonuses', (select coalesce(jsonb_agg(jsonb_build_object(
        'code', b.code, 'name', b.name, 'description', b.description, 'value', public.market_price(b.value_usd, m.code))
        order by b.sort), '[]') from public.catalogue_bonuses b),
    'hourly_rate', public.market_price(coalesce((public._term('hourly_rate')->>'usd')::numeric, 95), m.code, true),
    'rush_percent', coalesce((public._term('rush')->>'percent')::numeric, 25),
    'payment_plans', jsonb_build_array('50_50', '40_30_30'),
    'guarantees', public._term('guarantees'),
    'notes', 'Prices exclude tax and payment-processor fees. Never quote by hand: use quote_deal.');
end $$;

-- Live portfolio projects to cite in outreach and proposals (filters are case-insensitive substrings).
create or replace function public.get_portfolio(p_sector text default null, p_kind text default null, p_search text default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_member() then raise exception 'Not a registered Squad CRM agent' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'slug', p.slug, 'name', p.name, 'sector', p.sector, 'kind', p.kind, 'tagline', p.tagline,
      'description', p.description, 'languages', p.languages, 'tags', to_jsonb(p.tags),
      'live_url', p.live_url,
      'case_study_url', case when p.case_study then 'https://marvzstudio.com/work/' || p.slug || '/' end)
      order by p.case_study desc, p.sort), '[]')
    from public.portfolio_projects p
   where p.active
     and (p_sector is null or p.sector ilike '%' || p_sector || '%')
     and (p_kind   is null or p.kind   ilike '%' || p_kind   || '%')
     and (p_search is null or concat_ws(' ', p.name, p.sector, p.kind, p.tagline, p.description, array_to_string(p.tags, ' '))
                              ilike '%' || p_search || '%'));
end $$;

revoke execute on function public.nice_price(numeric, boolean), public.market_price(numeric, text, boolean),
  public.get_price_list(text), public.get_portfolio(text, text, text) from public, anon;
grant execute on function public.nice_price(numeric, boolean), public.market_price(numeric, text, boolean),
  public.market_price(numeric, text), public.quote_deal(text, jsonb, text, payment_plan, boolean, text),
  public.start_care_plan(uuid, text, int, text),
  public.get_price_list(text), public.get_portfolio(text, text, text)
to authenticated, service_role;
