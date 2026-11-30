CREATE DATABASE payments;
\connect payments

CREATE TABLE deposits (
  reservation_id text PRIMARY KEY,
  amount_cents   integer NOT NULL CHECK (amount_cents > 0),
  status         text NOT NULL CHECK (status IN ('Paid', 'Declined'))
);
