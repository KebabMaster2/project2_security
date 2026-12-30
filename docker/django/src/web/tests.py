from django.contrib.auth.models import User
from django.test import Client, TestCase, override_settings

@override_settings(ALLOWED_HOSTS=["testserver"])
class SecurityBaselineTests(TestCase):
    def setUp(self):
        User.objects.create_user("securityadmin", password="test-only-password-123")

    def test_public(self):
        for url in ("/", "/health/", "/api/status/", "/search/?q=upf"):
            self.assertEqual(self.client.get(url, secure=True).status_code, 200, url)

    def test_protected_redirect(self):
        for url in ("/profile/", "/feedback/"):
            r = self.client.get(url, secure=True)
            self.assertEqual((r.status_code, r["Location"].startswith("/accounts/login/")), (302, True))

    def test_csrf_and_headers(self):
        c = Client(enforce_csrf_checks=True)
        c.force_login(User.objects.get())
        r = c.get("/feedback/", secure=True)
        token = r.cookies["csrftoken"].value
        self.assertTrue(r.cookies["csrftoken"]["secure"])
        self.assertEqual(r["Strict-Transport-Security"], "max-age=3600")
        self.assertEqual(r["X-Frame-Options"], "DENY")
        self.assertEqual(r["X-Content-Type-Options"], "nosniff")
        self.assertEqual(r["Referrer-Policy"], "same-origin")
        ref = {"HTTP_REFERER": "https://testserver/feedback/"}
        self.assertEqual(c.post("/feedback/", {"message": "x"}, secure=True, **ref).status_code, 403)
        self.assertEqual(c.post("/feedback/", {"message": "x", "csrfmiddlewaretoken": token}, secure=True, **ref).status_code, 200)

    def test_search_escapes_input(self):
        r = self.client.get("/search/", {"q": "<script>"}, secure=True)
        self.assertNotContains(r, "<script>")
