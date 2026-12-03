-- V15. A per-account lock on wrong passwords.
--
-- failed_logins counts wrong passwords in a row and goes back to zero on a
-- right one. From the fifth, login_locked_until holds the moment the account
-- may try again; until then every password, right or wrong, is refused with
-- the same answer a wrong one gets.
--
-- Existing rows take zero and null, which is an account with no misses. One
-- change per statement, as in V13.

alter table users
    add column failed_logins int not null default 0;

alter table users
    add column login_locked_until datetime(6) null;
