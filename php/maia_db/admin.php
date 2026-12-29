<?php
    /*
     * is_an_administrator(): Returns true if the specified user is
     *                        the superadministrator or the admin
     *                        of one or more domains, false otherwise.
     */
function is_an_administrator($uid)
{
    $user_level = get_user_level($uid);

    return ($user_level == "A" || $user_level == "S");
}


    /*
     * is_superadmin(): Returns true if the specified user is the
     *                  superadministrator, false otherwise.
     */
function is_superadmin($uid)
{
    $user_level = get_user_level($uid);

    return ($user_level == "S");
}


    /*
     * get_superadmin_id(): Returns the Maia user ID of the
     *                      superadministrator, or 0 if no one has
     *                      superadministrator privileges.
     */
function get_superadmin_id()
{
    global $dbh;

    $super_id = 0;
    $select = "SELECT id FROM maia_users WHERE user_level = 'S'";

    $sth = $dbh->prepare($select);
    $res = $sth->execute();

    if ($row = $sth->fetch()) {
        $super_id = $row["id"];
    }

    return $super_id;
}


    /*
     * set_superadmin_id(): Makes the specified user the superadministrator.
     */
function set_superadmin_id($uid)
{
    global $dbh;

    if (get_superadmin_id() == 0) {
        $sth = $dbh->prepare(
            "UPDATE maia_users SET user_level = 'S' " .
                  "WHERE id = ?"
        );
        $sth->execute(array($uid));

        return true;
    } else {
        return false;
    }
}


    /*
     * unset_superadmin_id(): Demotes the current superadministrator to
     *                        regular (U)ser status.
     */
function unset_superadmin_id($uid)
{
    global $dbh;

    $super_id = get_superadmin_id();
    if ($super_id == $uid) {
        $sth = $dbh->prepare(
            "UPDATE maia_users SET user_level = 'U' " .
                  "WHERE id = ?"
        );
        $sth->execute(array($uid));

        return true;
    } else {
        return false;
    }
}


    /*
     * domains_of_admin(): The domains that an administrator looks after, in
     *                     lower case and with the "@" that they are kept with.
     */
function domains_of_admin($uid)
{
    global $dbh;

    $sth = $dbh->prepare(
        "SELECT domain FROM maia_domains, maia_domain_admins " .
              "WHERE maia_domains.id = maia_domain_admins.domain_id " .
              "AND maia_domain_admins.admin_id = ? ORDER BY domain ASC"
    );
    $sth->execute(array($uid));

    return array_map('strtolower', $sth->fetchAll(PDO::FETCH_COLUMN));
}


    /*
     * is_in_domains(): Whether an address is in one of these domains, given
     *                  as domains_of_admin() has them.
     */
function is_in_domains($email, $domains)
{
    $at = strrpos($email, "@");

    return $at !== false && in_array(strtolower(substr($email, $at)), $domains, true);
}


    /*
     * The two lists below are what adminusers.php offers an administrator,
     * and all that xadminusers.php lets him change: a form can be sent with
     * any number in it. The superadministrator has everyone's; any other has
     * the ordinary users' of the domains that he looks after.
     *
     * addresses_for_admin(): E-mail addresses, as address => ID, to delete
     *                        or, with $with_own, to link to an account: his
     *                        own are in it then, too.
     */
function addresses_for_admin($uid, $with_own = false)
{
    global $dbh;

    $super = is_superadmin($uid);
    $domains = $super ? array() : domains_of_admin($uid);
    $list = array();
    $sth = $dbh->prepare(
        "SELECT users.email, users.id, users.maia_user_id, maia_users.user_level " .
              "FROM users LEFT JOIN maia_users ON users.maia_user_id = maia_users.id"
    );
    $sth->execute();
    while ($row = $sth->fetch()) {
        if (substr($row["email"], 0, 1) == "@") {
            continue;    // a domain's default account
        }
        if ($super || (is_in_domains($row["email"], $domains) &&
                       ($row["user_level"] == 'U' || ($with_own && $row["maia_user_id"] == $uid)))) {
            $list[$row["email"]] = $row["id"];
        }
    }
    ksort($list);

    return $list;
}


    /*
     * accounts_for_admin(): Accounts, as name => ID. With $to_link, those
     *                       that an address can be linked to: he looks after
     *                       at least one of their addresses, or it is his
     *                       own. Otherwise those that he can delete: he looks
     *                       after every address that they have, as all of them
     *                       go with the account.
     */
function accounts_for_admin($uid, $to_link = false)
{
    global $dbh;

    $super = is_superadmin($uid);
    $domains = $super ? array() : domains_of_admin($uid);
    $his = array();
    $others = array();
    if (!$super) {
        $sth = $dbh->prepare("SELECT email, maia_user_id FROM users");
        $sth->execute();
        while ($row = $sth->fetch()) {
            if (is_in_domains($row["email"], $domains)) {
                $his[$row["maia_user_id"]] = true;
            } else {
                $others[$row["maia_user_id"]] = true;
            }
        }
    }
    $list = array();
    $sth = $dbh->prepare("SELECT user_name, id, user_level FROM maia_users");
    $sth->execute();
    while ($row = $sth->fetch()) {
        $id = $row["id"];
        if (substr($row["user_name"], 0, 1) == "@") {
            continue;    // a domain's default account
        }
        if ($super) {
            $may = ($to_link || $row["user_level"] != 'S');
        } elseif ($to_link) {
            $may = isset($his[$id]) && ($row["user_level"] == 'U' || $id == $uid);
        } else {
            $may = isset($his[$id]) && !isset($others[$id]) && $row["user_level"] == 'U';
        }
        if ($may) {
            $list[$row["user_name"]] = $id;
        }
    }
    ksort($list);

    return $list;
}


    /*
     * picked_from(): What a form asks for, a number or several, of what is
     *                in such a list; the rest, if any, goes to $refused.
     */
function picked_from($list, $asked, &$refused)
{
    $ids = array_flip(array_map('strval', $list));
    $picked = array();
    $refused = array();
    foreach ((array) $asked as $id) {
        if (is_string($id) && isset($ids[trim($id)])) {
            $picked[] = trim($id);
        } else {
            $refused[] = is_string($id) ? intval($id) : 0;
        }
    }

    return $picked;
}
