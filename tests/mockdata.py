"""Fake logged-in session + sample data for testing the store and rider apps offline."""
import json, time, datetime, random
REF = 'tefofeybcarizgbwngld'
OWNER = '00000000-0000-0000-0000-0000000000a1'
R1 = '00000000-0000-0000-0000-0000000000b1'
R2 = '00000000-0000-0000-0000-0000000000b2'
def session(uid, email):
    return json.dumps({'access_token': 'test', 'refresh_token': 'test', 'token_type': 'bearer', 'expires_in': 3600 * 24 * 365,
                       'expires_at': int(time.time()) + 3600 * 24 * 365,
                       'user': {'id': uid, 'aud': 'authenticated', 'role': 'authenticated', 'email': email, 'app_metadata': {}, 'user_metadata': {}}})
def ist_today(offset=0):
    d = datetime.datetime.utcnow() + datetime.timedelta(hours=5, minutes=30) + datetime.timedelta(days=offset)
    return d.strftime('%Y-%m-%d')
def iso(mins_ago):
    return (datetime.datetime.utcnow() - datetime.timedelta(minutes=mins_ago)).strftime('%Y-%m-%dT%H:%M:%S.000Z')
NAMES = ['Ravi Kumar', 'Sana Shaikh', 'Priya N', 'Arjun Rao', 'Fatima B', 'Kiran M', 'Deepa S', 'Imran K', 'Lakshmi R', 'Vivek J']
SLOTS = ['7 AM – 9 AM', '9 AM – 11 AM', '11 AM – 1 PM', '5 PM – 7 PM', '7 PM – 9 PM']
def orders():
    rnd = random.Random(7); out = []
    st = ['new', 'new', 'confirmed', 'confirmed', 'ready', 'out_for_delivery', 'out_for_delivery', 'delivered', 'delivered', 'delivered', 'cancelled']
    for i, s in enumerate(st):
        kg = rnd.choice([0.5, 1, 1.5, 2])
        it = [{'id': 'curry', 'n': 'Chicken Curry Cut (With Skin)', 'kg': kg, 'u': 'kg'}]
        if i % 3 == 0: it.append({'id': 'm_chicken', 'n': 'Chicken Masala (pack)', 'kg': 1, 'u': 'pc'})
        if i % 4 == 1: it.append({'id': 'mt_curry', 'n': 'Mutton Curry Cut', 'kg': 1, 'u': 'kg'})
        amt = round(kg * 260 + (950 if i % 4 == 1 else 0) + (40 if i % 3 == 0 else 0))
        o = {'id': 1000 + i, 'code': 'T0201-%04d' % (4100 + i), 'phone': '98%08d' % (45000000 + i), 'name': NAMES[i % 10],
             'apartment': ['Prestige Lakeside', 'Sobha Dream', 'Brigade Cosmo'][i % 3], 'flat': 'B-%d0%d' % (i % 9 + 1, i % 7), 'address': 'Bhoganahalli, Bengaluru',
             'lat': 12.93 + i * 0.001, 'lng': 77.70 + i * 0.001, 'near': 'Near gate 2', 'items': it, 'total_kg': kg, 'slot': 'Today ' + SLOTS[i % 5],
             'delivery_date': ist_today(), 'amount': amt, 'paid': s not in ('new',) or i == 1, 'paid_at': iso(30) if s != 'new' else None, 'status': s,
             'created_at': iso(120 - i * 9), 'confirmed_at': iso(80) if s != 'new' else None, 'ready_at': iso(40) if s in ('ready', 'out_for_delivery', 'delivered') else None,
             'picked_at': iso(25) if s in ('out_for_delivery', 'delivered') else None, 'delivered_at': iso(5 + i) if s == 'delivered' else None,
             'partner_id': (R1 if i % 2 else R2) if s in ('confirmed', 'ready', 'out_for_delivery', 'delivered') else None,
             'rider_accepted_at': iso(20) if s in ('out_for_delivery', 'delivered') else None, 'free_item': i == 2, 'free_type': 'egg' if i == 2 else None,
             'note': 'Please cut small' if i == 3 else None, 'pay_token': '11111111-1111-1111-1111-11111111%04d' % i, 'delivery_fee': 0,
             'cancel_reason': 'Customer asked' if s == 'cancelled' else None, 'refund_status': None, 'refund_amount': None, 'photo_path': None}
        out.append(o)
    # tomorrow bookings
    for j in range(3):
        o = dict(out[j]); o['id'] = 2000 + j; o['code'] = 'T0301-%04d' % (5200 + j); o['delivery_date'] = ist_today(1); o['slot'] = 'Tomorrow ' + SLOTS[j]; o['status'] = 'confirmed'; o['paid'] = True; o['partner_id'] = None
        out.append(o)
    return out
STAFF = [{'user_id': OWNER, 'name': 'Owner', 'phone': '9945894378', 'role': 'owner', 'active': True, 'online': False, 'created_at': iso(99999)},
         {'user_id': R1, 'name': 'Salman', 'phone': '9000000001', 'role': 'partner', 'active': True, 'online': True, 'last_lat': 12.935, 'last_lng': 77.705, 'last_seen': iso(1), 'created_at': iso(9999)},
         {'user_id': R2, 'name': 'Ramesh', 'phone': '9000000002', 'role': 'partner', 'active': True, 'online': False, 'last_lat': 12.93, 'last_lng': 77.70, 'last_seen': iso(90), 'created_at': iso(9999)}]
def prices(cat):
    out = []
    for k, it in enumerate(cat):
        out.append({'item_id': it['id'], 'name': it['name'], 'price': it.get('price') or (260 if it['unit'] == 'kg' else 20), 'unit': it['unit'], 'descr': it.get('descr'),
                    'opts': None, 'emoji': None, 'active': True, 'sort': k, 'img': None, 'coming_soon': bool(it.get('off')), 'price2': None, 'set_on': ist_today(), 'updated_at': iso(60)})
    return out
SETTINGS = [{'key': 'store_mode', 'value': 'open'}, {'key': 'store_open', 'value': 'true'}, {'key': 'upi_id', 'value': 'test@upi'}, {'key': 'shop_phone', 'value': '9945894378'},
            {'key': 'small_fee', 'value': '20'}, {'key': 'free_above', 'value': '199'}]
def rider_stats():
    return [{'user_id': s['user_id'], 'name': s['name'], 'phone': s['phone'], 'active': True, 'online': s['online'], 'last_lat': s.get('last_lat'), 'last_lng': s.get('last_lng'),
             'last_seen': s.get('last_seen'), 'online_since': iso(120) if s['online'] else None, 'online_min': 140 if s['online'] else 30, 'delivered': 3 if s['online'] else 1,
             'avg_min': 18, 'active_orders': 2 if s['online'] else 1} for s in STAFF if s['role'] == 'partner']
def route_body(url, method, role='owner', cat=None):
    """Return JSON text for a Supabase REST/RPC request."""
    path = url.split('supabase.co')[1]
    if '/auth/v1/' in path:
        return json.dumps({'id': OWNER})
    if '/rpc/' in path:
        fn = path.split('/rpc/')[1].split('?')[0]
        return json.dumps({'claim_owner': role, 'rider_stats': rider_stats(), 'catalog': cat or [], 'my_role': role,
                           'rider_set_online': {'online': True, 'assigned': 0}}.get(fn))
    table = path.split('/rest/v1/')[1].split('?')[0]
    if method != 'GET':
        return '[]'
    data = {'orders': orders(), 'staff': STAFF, 'prices': prices(cat or []), 'settings': SETTINGS, 'payment_log': [], 'feedback': [
        {'id': 1, 'kind': 'review', 'rating': 5, 'message': 'Very fresh, cut well', 'name': 'Ravi', 'phone': '9845000001', 'order_code': 'T0201-4107', 'created_at': iso(300)},
        {'id': 2, 'kind': 'suggestion', 'rating': None, 'message': '[PARTNER REQUEST] Shop: Sri Meats | Area: Varthur', 'name': 'Anil', 'phone': '9845000002', 'order_code': None, 'created_at': iso(500)}],
        'customers': [{'phone': '98%08d' % (45000000 + i), 'name': NAMES[i % 10], 'total_orders': i + 1, 'stamps': i % 6, 'created_at': iso(9000)} for i in range(10)],
        'staff_requests': [], 'staff_invites': [], 'weekly': [], 'rider_shifts': [], 'wa_inbox': []}.get(table, [])
    return json.dumps(data)
