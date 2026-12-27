import unittest
from unittest.mock import patch, MagicMock
import json
import sys
import os
import urllib.parse

# Add parent directory to path
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..')))

import handler


class TestBounceHandler(unittest.TestCase):

    def setUp(self):
        """Reset global caches before each test"""
        handler._config_cache = None
        handler._secrets_cache = None
        handler._secrets_client = None

    @patch.dict(os.environ, {
        'AIRTABLE_SECRET_NAME': 'test-secret',
        'ENVIRONMENT': 'test'
    })
    def test_get_config(self):
        """Test configuration loading from environment variables"""
        config = handler.get_config()
        self.assertEqual(config['airtable_secret_name'], 'test-secret')
        self.assertEqual(config['environment'], 'test')

    @patch('handler.urllib.request.urlopen')
    @patch('handler.get_airtable_credentials')
    def test_find_record_by_email_found(self, mock_creds, mock_urlopen):
        """Test finding Airtable record by email address"""
        # Mock credentials
        mock_creds.return_value = {
            'airtable_api_key': 'test_key',
            'airtable_base_id': 'appTEST123',
            'airtable_table_name': 'Email Aliases'
        }

        # Mock Airtable API response
        mock_response = MagicMock()
        mock_response.read.return_value = json.dumps({
            'records': [
                {
                    'id': 'recABC123',
                    'fields': {
                        'Alias': 'testuser',
                        'Email': 'test@example.com',
                        'Status': 'active',
                        'bounce_count': 0
                    }
                }
            ]
        }).encode('utf-8')
        mock_urlopen.return_value.__enter__.return_value = mock_response

        # Test
        records = handler.find_live_airtable_records_by_email('test@example.com')

        # Assert
        self.assertEqual(len(records), 1)
        record = records[0]
        self.assertEqual(record['id'], 'recABC123')
        self.assertEqual(record['fields']['Email'], 'test@example.com')

    @patch('handler.urllib.request.urlopen')
    @patch('handler.get_airtable_credentials')
    def test_find_record_by_email_not_found(self, mock_creds, mock_urlopen):
        """Test finding Airtable record when email doesn't exist"""
        mock_creds.return_value = {
            'airtable_api_key': 'test_key',
            'airtable_base_id': 'appTEST123',
            'airtable_table_name': 'Email Aliases'
        }

        # Mock empty response
        mock_response = MagicMock()
        mock_response.read.return_value = json.dumps({
            'records': []
        }).encode('utf-8')
        mock_urlopen.return_value.__enter__.return_value = mock_response

        # Test
        records = handler.find_live_airtable_records_by_email('nonexistent@example.com')

        # Assert
        self.assertEqual(records, [])

    @patch('handler.urllib.request.urlopen')
    @patch('handler.get_airtable_credentials')
    def test_update_airtable_record(self, mock_creds, mock_urlopen):
        """Test updating Airtable record"""
        mock_creds.return_value = {
            'airtable_api_key': 'test_key',
            'airtable_base_id': 'appTEST123',
            'airtable_table_name': 'Email Aliases'
        }

        # Mock successful update response
        mock_response = MagicMock()
        mock_response.read.return_value = json.dumps({
            'id': 'recABC123',
            'fields': {
                'bounce_count': 1,
                'Status': 'bouncing'
            }
        }).encode('utf-8')
        mock_urlopen.return_value.__enter__.return_value = mock_response

        # Test
        updates = {'bounce_count': 1, 'Status': 'bouncing'}
        result = handler.update_airtable_record('recABC123', updates)

        # Assert
        self.assertIsNotNone(result)
        self.assertEqual(result['id'], 'recABC123')

    @patch('handler.find_live_airtable_records_by_email')
    @patch('handler.update_airtable_record')
    def test_handle_permanent_bounce(self, mock_update, mock_find):
        """Test permanent bounce disables alias"""
        # Mock Airtable record
        mock_find.return_value = [{
            'id': 'recABC123',
            'fields': {
                'Alias': 'testuser',
                'Email': 'test@example.com',
                'Status': 'active',
                'bounce_count': 0
            }
        }]

        # Bounce message
        message = {
            'notificationType': 'Bounce',
            'bounce': {
                'bounceType': 'Permanent',
                'bouncedRecipients': [
                    {'emailAddress': 'test@example.com'}
                ],
                'timestamp': '2026-01-28T12:00:00.000Z'
            }
        }

        # Test
        handler.handle_bounce(message)

        # Assert
        mock_update.assert_called_once()
        call_args = mock_update.call_args[0]
        self.assertEqual(call_args[0], 'recABC123')
        updates = call_args[1]
        self.assertEqual(updates['Status'], 'bouncing')
        self.assertEqual(updates['bounce_count'], 1)
        self.assertEqual(updates['last_bounce_type'], 'Permanent')
        self.assertEqual(updates['last_bounce_date'], '2026-01-28')

    @patch('handler.find_live_airtable_records_by_email')
    @patch('handler.update_airtable_record')
    def test_handle_transient_bounce(self, mock_update, mock_find):
        """Test transient bounce increments counter but keeps active"""
        mock_find.return_value = [{
            'id': 'recABC123',
            'fields': {
                'Alias': 'testuser',
                'Email': 'test@example.com',
                'Status': 'active',
                'bounce_count': 2
            }
        }]

        message = {
            'notificationType': 'Bounce',
            'bounce': {
                'bounceType': 'Transient',
                'bouncedRecipients': [
                    {'emailAddress': 'test@example.com'}
                ],
                'timestamp': '2026-01-28T12:00:00.000Z'
            }
        }

        handler.handle_bounce(message)

        call_args = mock_update.call_args[0]
        updates = call_args[1]
        # Transient bounce should NOT change status
        self.assertNotIn('Status', updates)
        self.assertEqual(updates['bounce_count'], 3)
        self.assertEqual(updates['last_bounce_type'], 'Transient')

    @patch('handler.find_live_airtable_records_by_email')
    @patch('handler.update_airtable_record')
    def test_handle_bounce_no_record(self, mock_update, mock_find):
        """Test bounce handling when no Airtable record exists"""
        mock_find.return_value = []

        message = {
            'notificationType': 'Bounce',
            'bounce': {
                'bounceType': 'Permanent',
                'bouncedRecipients': [
                    {'emailAddress': 'unknown@example.com'}
                ],
                'timestamp': '2026-01-28T12:00:00.000Z'
            }
        }

        # Test - should not raise exception
        handler.handle_bounce(message)

        # Assert - update should not be called
        mock_update.assert_not_called()

    @patch('handler.find_live_airtable_records_by_email')
    @patch('handler.update_airtable_record')
    def test_handle_complaint(self, mock_update, mock_find):
        """Test complaint disables alias immediately"""
        mock_find.return_value = [{
            'id': 'recABC123',
            'fields': {
                'Alias': 'testuser',
                'Email': 'test@example.com',
                'Status': 'active',
                'complaint_count': 0
            }
        }]

        message = {
            'notificationType': 'Complaint',
            'complaint': {
                'complainedRecipients': [
                    {'emailAddress': 'test@example.com'}
                ],
                'timestamp': '2026-01-28T12:00:00.000Z'
            }
        }

        handler.handle_complaint(message)

        call_args = mock_update.call_args[0]
        updates = call_args[1]
        self.assertEqual(updates['Status'], 'bouncing')
        self.assertEqual(updates['complaint_count'], 1)
        self.assertEqual(updates['last_complaint_date'], '2026-01-28')

    @patch('handler.find_live_airtable_records_by_email')
    @patch('handler.update_airtable_record')
    def test_handle_multiple_recipients(self, mock_update, mock_find):
        """Test handling bounce with multiple recipients"""
        mock_find.side_effect = [
            [{
                'id': 'recABC123',
                'fields': {'Email': 'test1@example.com', 'bounce_count': 0}
            }],
            [{
                'id': 'recDEF456',
                'fields': {'Email': 'test2@example.com', 'bounce_count': 1}
            }]
        ]

        message = {
            'notificationType': 'Bounce',
            'bounce': {
                'bounceType': 'Permanent',
                'bouncedRecipients': [
                    {'emailAddress': 'test1@example.com'},
                    {'emailAddress': 'test2@example.com'}
                ],
                'timestamp': '2026-01-28T12:00:00.000Z'
            }
        }

        handler.handle_bounce(message)

        # Assert both records were updated
        self.assertEqual(mock_update.call_count, 2)

    @patch('handler.init_sentry')
    @patch('handler.handle_bounce')
    def test_lambda_handler_bounce(self, mock_handle_bounce, mock_init_sentry):
        """Test Lambda handler with bounce notification"""
        event = {
            'Records': [
                {
                    'EventSource': 'aws:sns',
                    'Sns': {
                        'Message': json.dumps({
                            'notificationType': 'Bounce',
                            'bounce': {
                                'bounceType': 'Permanent',
                                'bouncedRecipients': [
                                    {'emailAddress': 'test@example.com'}
                                ],
                                'timestamp': '2026-01-28T12:00:00.000Z'
                            }
                        })
                    }
                }
            ]
        }

        result = handler.lambda_handler(event, None)

        self.assertEqual(result['statusCode'], 200)
        mock_handle_bounce.assert_called_once()
        mock_init_sentry.assert_called_once()

    @patch('handler.init_sentry')
    @patch('handler.handle_complaint')
    def test_lambda_handler_complaint(self, mock_handle_complaint, mock_init_sentry):
        """Test Lambda handler with complaint notification"""
        event = {
            'Records': [
                {
                    'EventSource': 'aws:sns',
                    'Sns': {
                        'Message': json.dumps({
                            'notificationType': 'Complaint',
                            'complaint': {
                                'complainedRecipients': [
                                    {'emailAddress': 'test@example.com'}
                                ],
                                'timestamp': '2026-01-28T12:00:00.000Z'
                            }
                        })
                    }
                }
            ]
        }

        result = handler.lambda_handler(event, None)

        self.assertEqual(result['statusCode'], 200)
        mock_handle_complaint.assert_called_once()

    @patch('handler.init_sentry')
    def test_lambda_handler_unknown_notification(self, mock_init_sentry):
        """Test Lambda handler with unknown notification type"""
        event = {
            'Records': [
                {
                    'EventSource': 'aws:sns',
                    'Sns': {
                        'Message': json.dumps({
                            'notificationType': 'Unknown',
                        })
                    }
                }
            ]
        }

        result = handler.lambda_handler(event, None)

        # Should still return success but log unknown type
        self.assertEqual(result['statusCode'], 200)


def row(record_id, status, **fields):
    return {'id': record_id, 'fields': {'Status': status, **fields}}


def notification(kind):
    """Build an SES message for test@example.com."""
    recipients = [{'emailAddress': 'test@example.com'}]
    timestamp = '2026-01-28T12:00:00.000Z'
    if kind == 'Complaint':
        return {'complaint': {'complainedRecipients': recipients, 'timestamp': timestamp}}
    return {'bounce': {'bounceType': kind, 'bouncedRecipients': recipients, 'timestamp': timestamp}}


@patch('handler.get_airtable_credentials', return_value={
    'airtable_api_key': 'test_key',
    'airtable_base_id': 'appTEST123',
    'airtable_table_name': 'Email Aliases'
})
class TestLiveRows(unittest.TestCase):
    """Runs the handlers against a fake Airtable behind urlopen."""

    def run_handler(self, handle, kind, rows):
        """Return ({record_id: updated fields}, [decoded formulas])."""
        updates, formulas = {}, []

        def fake_urlopen(req):
            url = urllib.parse.urlsplit(req.full_url)
            if req.get_method() == 'PATCH':
                body = json.loads(req.data)
                updates[url.path.rsplit('/', 1)[-1]] = body['fields']
                result = body
            else:
                formula = urllib.parse.parse_qs(url.query)['filterByFormula'][0]
                formulas.append(formula)
                # Like Airtable: apply the Status filter only if the formula has one
                result = {'records': [
                    r for r in rows
                    if '{Status}' not in formula
                    or f"{{Status}}='{r['fields']['Status']}'" in formula
                ]}
            response = MagicMock()
            response.__enter__.return_value.read.return_value = json.dumps(result).encode()
            return response

        with patch('handler.urllib.request.urlopen', side_effect=fake_urlopen):
            handle(notification(kind))
        return updates, formulas

    def test_permanent_bounce_skips_canceled_row(self, mock_creds):
        updates, _ = self.run_handler(handler.handle_bounce, 'Permanent', [
            row('rec1', 'canceled'), row('rec2', 'active')])
        self.assertEqual(list(updates), ['rec2'])
        self.assertEqual(updates['rec2']['Status'], 'bouncing')

    def test_permanent_bounce_updates_all_live_rows(self, mock_creds):
        updates, _ = self.run_handler(handler.handle_bounce, 'Permanent', [
            row('rec1', 'active', bounce_count=1), row('rec2', 'past_due', bounce_count=4)])
        self.assertEqual({k: (v['Status'], v['bounce_count']) for k, v in updates.items()},
                         {'rec1': ('bouncing', 2), 'rec2': ('bouncing', 5)})

    def test_complaint_updates_all_live_rows(self, mock_creds):
        updates, _ = self.run_handler(handler.handle_complaint, 'Complaint', [
            row('rec1', 'active', complaint_count=1), row('rec2', 'bouncing', complaint_count=4)])
        self.assertEqual({k: (v['Status'], v['complaint_count']) for k, v in updates.items()},
                         {'rec1': ('bouncing', 2), 'rec2': ('bouncing', 5)})

    def test_transient_bounce_leaves_status(self, mock_creds):
        updates, _ = self.run_handler(handler.handle_bounce, 'Transient', [
            row('rec1', 'active'), row('rec2', 'past_due')])
        self.assertEqual(len(updates), 2)
        for fields in updates.values():
            self.assertNotIn('Status', fields)

    def test_only_canceled_rows_no_update(self, mock_creds):
        for handle, kind in ((handler.handle_bounce, 'Permanent'),
                             (handler.handle_complaint, 'Complaint')):
            updates, _ = self.run_handler(handle, kind, [row('rec1', 'canceled')])
            self.assertEqual(updates, {})

    def test_request_url_has_status_filter(self, mock_creds):
        _, formulas = self.run_handler(handler.handle_bounce, 'Permanent', [])
        self.assertEqual(formulas, [
            "AND({Email}='test@example.com', "
            "OR({Status}='active', {Status}='past_due', {Status}='bouncing'))"])

    def test_formula_escapes_quote_and_backslash(self, mock_creds):
        with patch('handler.urllib.request.urlopen') as mock_urlopen:
            response = mock_urlopen.return_value.__enter__.return_value
            response.read.return_value = b'{"records": []}'
            handler.find_live_airtable_records_by_email("o'brien\\x@example.com")
        url = mock_urlopen.call_args[0][0].full_url
        formula = urllib.parse.parse_qs(urllib.parse.urlsplit(url).query)['filterByFormula'][0]
        self.assertIn("{Email}='o\\'brien\\\\x@example.com'", formula)


if __name__ == '__main__':
    unittest.main()
