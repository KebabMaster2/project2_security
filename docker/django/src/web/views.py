from django.contrib.auth.decorators import login_required
from django.http import JsonResponse
from django.shortcuts import render
from django.views.decorators.http import require_GET, require_http_methods
from .forms import FeedbackForm, SearchForm

CATALOG = ["AMF", "SMF", "UPF", "AUSF", "UDM", "UDR", "NRF", "PCF", "NSSF", "SCP", "gNB", "UE"]

@require_GET
def index(request):
    return render(request, "web/index.html")

@require_GET
def health(request):
    return JsonResponse({"service": "project2-django", "status": "ok", "project": "Telecommunication Security"})

@require_GET
def status(request):
    return JsonResponse({"api": "v1", "status": "ok", "https": request.is_secure()})

@require_GET
def search(request):
    form = SearchForm(request.GET)
    q = form.cleaned_data["q"] if form.is_valid() else ""
    hits = [c for c in CATALOG if q and q.lower() in c.lower()]
    return render(request, "web/search.html", {"form": form, "q": q, "hits": hits})

@login_required
@require_GET
def profile(request):
    return render(request, "web/profile.html")

@login_required
@require_http_methods(["GET", "POST"])
def feedback(request):
    received = None
    form = FeedbackForm(request.POST or None)
    if request.method == "POST" and form.is_valid():
        received, form = form.cleaned_data["message"], FeedbackForm()
    return render(request, "web/feedback.html", {"form": form, "received": received})
