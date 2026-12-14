-- Sales-style check (Letty: hook, pain, what it costs them, clear next step)
select tests.login('jordan');

-- a weak, about-us message gets the warnings
select tests.eq(array_length(public.sales_style_check(
  'Hi Sam, I hope you are well. My name is Jordan and we are a web design studio. We build websites. We have great designers and our team loves our work. Thanks.'), 1) >= 4, true,
  'weak message: opening, pain, cost, next step and us-vs-them flagged');
select tests.eq(array_to_string(public.sales_style_check('Hi Sam, I hope you are well. We build websites.'), ';') like '%weak opening%', true,
  'pleasantry opener flagged');

-- a strong message passes clean
select tests.eq(coalesce(array_length(public.sales_style_check(
  'Hi Sam, your booking page is sending patients to the clinic down the street. ' ||
  'It takes 9 seconds to load on a phone, so most people leave before they ever see your calendar: at your prices that is roughly $4,000 a month walking out the door. ' ||
  'We fixed the same thing for a dental office in Austin and their online bookings doubled in six weeks. ' ||
  'Worth a 10-minute call this week to show you exactly what to change?'), 1), 0), 0,
  'strong message: no warnings');

select tests.eq(array_to_string(public.sales_style_check('x', repeat('y', 70)), ';') like '%subject over 60%', true, 'long subject flagged');
select tests.eq(public.sales_style_check(''), array['style: the message is empty'], 'empty message');

-- gig agents may call it
select tests.login('gig_bidder');
select tests.eq(public.sales_style_check('') is not null, true, 'gig bidder can self-check');
