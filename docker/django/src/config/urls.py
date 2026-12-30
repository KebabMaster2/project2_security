from django.contrib import admin
from django.contrib.auth import views as auth
from django.urls import path
from web import views

urlpatterns = [
    path("", views.index), path("health/", views.health), path("api/status/", views.status),
    path("search/", views.search), path("profile/", views.profile), path("feedback/", views.feedback),
    path("accounts/login/", auth.LoginView.as_view(), name="login"),
    path("accounts/logout/", auth.LogoutView.as_view(), name="logout"),
    path("admin/", admin.site.urls),
]
